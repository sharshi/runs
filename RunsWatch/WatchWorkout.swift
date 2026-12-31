import Foundation
import HealthKit
import Observation

/// One indoor run on the Watch. The Watch measures heart rate and energy, which also fill the Activity rings;
/// the distance comes only from the sensor. All of it goes into a single workout in Health.
@MainActor @Observable
final class WatchWorkout: NSObject {
    enum Phase { case idle, starting, running, saving }

    private(set) var phase = Phase.idle
    private(set) var tally = TreadmillTally()
    private(set) var heartRate: Double?
    private(set) var message: String?

    @ObservationIgnored private let sensor: TreadmillSensor
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var started = Date.now
    /// Distance already in the workout, and the time it reaches to.
    @ObservationIgnored private var written = 0.0
    @ObservationIgnored private var writtenAt = Date.now

    private static let distance = HKQuantityType(.distanceWalkingRunning)

    init(sensor: TreadmillSensor) {
        self.sensor = sensor
        super.init()
        sensor.onStatus = { [weak self] in self?.heard($0) }
    }

    func start() async {
        guard phase == .idle else { return }
        phase = .starting
        message = nil
        do {
            let share: Set<HKSampleType> = [HKObjectType.workoutType(), Self.distance, HKQuantityType(.activeEnergyBurned), HKQuantityType(.heartRate)]
            try await store.requestAuthorization(toShare: share, read: [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), Self.distance])
            guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized,
                  store.authorizationStatus(for: Self.distance) == .sharingAuthorized else {
                message = "Let Treadmile save workouts and distance in Settings, Health."
                phase = .idle
                return
            }
            let setup = HKWorkoutConfiguration()
            setup.activityType = .running
            setup.locationType = .indoor
            let session = try HKWorkoutSession(healthStore: store, configuration: setup)
            let builder = session.associatedWorkoutBuilder()
            let source = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: setup)
            // The Watch's own guess from your arm would be added on top of the sensor's distance.
            source.disableCollection(for: Self.distance)
            builder.dataSource = source
            builder.delegate = self
            session.delegate = self
            self.session = session
            self.builder = builder

            started = .now; writtenAt = started; written = 0
            tally = TreadmillTally(); heartRate = nil
            // Whatever the sensor counted before now isn't part of this run.
            if let status = sensor.status { tally.update(status, sinceStart: 0) }
            session.startActivity(with: started)
            try await builder.beginCollection(at: started)
            phase = .running
        } catch {
            session?.end()
            session = nil; builder = nil
            message = error.localizedDescription
            phase = .idle
        }
    }

    private func heard(_ status: TreadmillStatus) {
        guard phase == .running else { return }
        tally.update(status, sinceStart: Date.now.timeIntervalSince(started))
        if Date.now.timeIntervalSince(writtenAt) >= 5 { Task { await writeDistance() } }
    }

    /// Adds what the belt covered since last time. After a dropped connection that's one longer piece.
    private func writeDistance() async {
        guard let builder, !tally.pretend, !sensor.demo else { return }
        let now = Date.now, meters = tally.meters - written, from = writtenAt
        writtenAt = now
        guard meters > 0, now > from else { return }
        written += meters
        let sample = HKQuantitySample(type: Self.distance, quantity: HKQuantity(unit: .meter(), doubleValue: meters), start: from, end: now)
        do { try await builder.addSamples([sample]) } catch { written -= meters; writtenAt = from }
    }

    func stop() async {
        guard phase == .running, let session, let builder else { return }
        phase = .saving
        let end = Date.now
        // Without the sensor at the end, the distance may be short. The iPhone can still fill it in.
        let complete = sensor.status?.profile == .treadmill && tally.session != nil
        await writeDistance()
        session.stopActivity(with: end)
        do {
            if tally.pretend || sensor.demo {
                builder.discardWorkout()
                let metric = Locale.current.measurementSystem == .metric
                let ran = String(format: "%.2f %@", tally.meters / (metric ? 1000 : 1609.344), metric ? "km" : "mi")
                message = sensor.demo ? "Demo finished: \(ran) in \(RunNumbers.clock(end.timeIntervalSince(started))). Not saved to Apple Health."
                    : "Pretend run. No workout saved."
            } else {
                try await builder.endCollection(at: end)
                var notes: [String: Any] = [HKMetadataKeyIndoorWorkout: true]
                // Tells the iPhone this distance is the sensor's, so it never writes a second workout.
                if complete { notes[TreadmillMath.exactKey] = true }
                try await builder.addMetadata(notes)
                _ = try await builder.finishWorkout()
                // Clear the sensor, unless it also holds distance from before this run.
                if complete, !tally.startedEarlier, let id = tally.session, sensor.status?.session == id { sensor.send(.reset(session: id)) }
                message = complete ? "Saved to Health." : "Saved, but the sensor was out of reach. Save it on your iPhone too, to fix the distance."
            }
        } catch {
            message = "Couldn't save: \(error.localizedDescription)"
        }
        session.end()
        self.session = nil; self.builder = nil
        phase = .idle
    }
}

extension WatchWorkout: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        // Something else ended it, such as starting another workout. Save what there is.
        guard toState == .ended else { return }
        Task { @MainActor in if workoutSession === session { await stop() } }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let why = error.localizedDescription
        Task { @MainActor in message = why }
    }

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let beats = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        guard let beats else { return }
        Task { @MainActor in heartRate = beats }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
