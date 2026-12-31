#if TREADMILE
import Foundation
import HealthKit
import Observation

/// Treadmill runs the sensor measured. They're in Documents, so they're backed up with the phone.
enum TreadmillRecords {
    private static let file = URL.documentsDirectory.appending(path: "Treadmill.json")
    static func load() -> [TreadmillRecord] { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([TreadmillRecord].self, from: $0) } ?? [] }
    static func save(_ records: [TreadmillRecord]) throws { try JSONEncoder().encode(records).write(to: file, options: .atomic) }
}

/// Keeps the sensor's runs and writes them to Apple Health. This is the only place the app writes there.
@MainActor @Observable
final class TreadmillStore {
    private(set) var records = TreadmillRecords.load()
    var saving = TreadmillSaving(rawValue: UserDefaults.standard.string(forKey: "treadmillSaving") ?? "") ?? .unlessRecorded {
        didSet { UserDefaults.standard.set(saving.rawValue, forKey: "treadmillSaving") }
    }

    @ObservationIgnored private let store = HKHealthStore()
    private static let distance = HKQuantityType(.distanceWalkingRunning)

    struct Problem: LocalizedError { var errorDescription: String? }

    /// Takes the finished run off the sensor, keeps it, and writes it to Health if the setting says to.
    /// Returns what to tell you.
    func finish(_ sensor: TreadmillSensor) async throws -> String {
        guard let s = sensor.status, s.active else { throw Problem(errorDescription: "The sensor has no run to save.") }
        // Only a treadmill's distance is a running workout.
        guard s.profile == .treadmill else { throw Problem(errorDescription: "Only treadmill runs are saved.") }
        // A pretend belt never stops, so it can be ended any time.
        guard !s.moving || s.simulated else { throw Problem(errorDescription: "Stop the belt first.") }
        let now = sensor.statusAt
        let counts = try await sensor.counts()
        var record = TreadmillRecord(session: s.session, start: now.addingTimeInterval(-s.elapsed), end: now.addingTimeInterval(-s.idle),
                                     revolutions: s.revolutions, circumference: sensor.circumference, movingSeconds: s.movingSeconds, counts: counts)
        // A demo run is kept in the app, so the whole flow can be tried. Health is for real workouts only.
        if sensor.demo {
            record.demo = true
            try keep(record)
            sensor.send(.reset(session: s.session))
            return "Demo run saved in Treadmile. It isn't written to Apple Health, which is only for real workouts."
        }
        // A pretend run is never saved, so made-up miles can't reach Health.
        if s.simulated {
            sensor.send(.reset(session: s.session))
            return String(format: "That was a pretend run of %.0f m over %d pieces. Nothing was saved.", record.meters, record.pieces.count)
        }
        // The same run again, if the sensor didn't hear last time that it was saved.
        if let old = records.first(where: { $0.session == record.session && abs($0.start.timeIntervalSince(record.start)) < 120 }) {
            record.id = old.id; record.workout = old.workout
        }
        try keep(record)
        // Only now is it safe to clear the sensor.
        sensor.send(.reset(session: s.session))
        if record.workout != nil { return "Already in Apple Health." }
        let other = try await recordedElsewhere(record)
        if saving.writes(recorded: other.recorded, byTreadmileWatch: other.byTreadmileWatch) {
            try await addToHealth(record)
            return "Saved to Apple Health."
        }
        if other.byTreadmileWatch { return "Treadmile on your Watch already saved this run." }
        return saving == .never ? "Kept in Runs. Not written to Health." : "Your Watch already recorded this run. Runs shows it with the sensor's distance."
    }

    private func keep(_ record: TreadmillRecord) throws {
        var all = records.filter { $0.id != record.id }
        all.append(record)
        all.sort { $0.start > $1.start }
        try TreadmillRecords.save(all)
        records = all
    }

    /// Forgets the run, and removes the copy the app wrote to Health. A Watch's workout is never touched.
    func delete(_ record: TreadmillRecord) async throws {
        if record.workout != nil { try await removeFromHealth(record) }
        let rest = records.filter { $0.id != record.id }
        try TreadmillRecords.save(rest)
        records = rest
    }

    private func recordedElsewhere(_ r: TreadmillRecord) async throws -> (recorded: Bool, byTreadmileWatch: Bool) {
        let during = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .running), HKQuery.predicateForSamples(withStart: r.start, end: r.end)
        ])
        let found = try await HKSampleQueryDescriptor(predicates: [.workout(during)], sortDescriptors: []).result(for: store)
        let watch = found.contains { $0.metadata?[TreadmillMath.exactKey] as? Bool == true }
        return (watch || found.contains { $0.sourceRevision.source != HKSource.default() }, watch)
    }

    func addToHealth(_ r: TreadmillRecord) async throws {
        if r.demo == true { throw Problem(errorDescription: "Demo runs aren't written to Apple Health.") }
        if try await recordedElsewhere(r).byTreadmileWatch { throw Problem(errorDescription: "Treadmile on your Watch already saved this run.") }
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), Self.distance]
        try await store.requestAuthorization(toShare: share, read: [HKObjectType.workoutType(), Self.distance])
        guard share.allSatisfy({ store.authorizationStatus(for: $0) == .sharingAuthorized }) else {
            throw Problem(errorDescription: "Let Runs write workouts and distance: Health app, your picture, Apps, Runs.")
        }
        let setup = HKWorkoutConfiguration()
        setup.activityType = .running
        setup.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: setup, device: nil)
        do {
            try await builder.beginCollection(at: r.start)
            // Distance in 10 second pieces, so it lines up with the Watch's heart rate over time.
            try await builder.addSamples(r.pieces.map { HKQuantitySample(type: Self.distance, quantity: HKQuantity(unit: .meter(), doubleValue: $0.meters), start: $0.start, end: $0.end) })
            let events = r.pauses.flatMap { [
                HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: $0.from, duration: 0), metadata: nil),
                HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: $0.to, duration: 0), metadata: nil)
            ] }
            if !events.isEmpty { try await builder.addWorkoutEvents(events) }
            try await builder.addMetadata([HKMetadataKeyIndoorWorkout: true, HKMetadataKeySyncIdentifier: r.id, HKMetadataKeySyncVersion: 1])
            try await builder.endCollection(at: r.end)
            guard let workout = try await builder.finishWorkout() else { throw Problem(errorDescription: "Health didn't save the run.") }
            var saved = r; saved.workout = workout.uuid.uuidString
            try keep(saved)
        } catch {
            builder.discardWorkout()
            throw error
        }
    }

    func removeFromHealth(_ r: TreadmillRecord) async throws {
        guard let id = r.workout.flatMap(UUID.init) else { return }
        let found = try await HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObject(with: id))], sortDescriptors: []).result(for: store)
        if let workout = found.first {
            _ = try await store.deleteObjects(of: Self.distance, predicate: HKQuery.predicateForObjects(from: workout))
            try await store.delete(workout)
        }
        var gone = r; gone.workout = nil
        try keep(gone)
    }
}
#endif
