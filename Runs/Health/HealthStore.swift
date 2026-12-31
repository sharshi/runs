import CoreLocation
import Foundation
import HealthKit
import Observation

@MainActor @Observable
final class HealthStore {
    enum State: Equatable { case idle, loading, ready, unavailable, failed(String) }

    private(set) var state = State.idle
    private(set) var runs: [RunSummary] = []
    /// Runs whose route turned up after they were first drawn, so their cards need redrawing.
    private(set) var lateRoutes: Set<String> = []
    @ObservationIgnored private var awaiting: Set<String> = []
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var details: [String: RunDetail] = [:]
    @ObservationIgnored private var workouts: [String: HKWorkout] = [:]

    func load() async {
        guard HKHealthStore.isHealthDataAvailable() else { state = .unavailable; return }
        state = .loading
        let read: Set<HKObjectType> = [
            HKObjectType.workoutType(), HKSeriesType.workoutRoute(), HKQuantityType(.heartRate),
            HKQuantityType(.distanceWalkingRunning), HKQuantityType(.activeEnergyBurned), HKQuantityType(.stepCount)
        ]
        do {
            try await store.requestAuthorization(toShare: [], read: read)
            let found = try await HKSampleQueryDescriptor(
                predicates: [.workout(HKQuery.predicateForWorkouts(with: .running))],
                sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
            ).result(for: store)
            details.removeAll()
            workouts = Dictionary(found.map { ($0.uuid.uuidString, $0) }, uniquingKeysWith: { a, _ in a })
            #if TREADMILE
            // The treadmill sensor's distance goes on the matching workouts, and the app's own duplicates are left out.
            let match = TreadmillMath.match(found.map {
                let exact = $0.metadata?[TreadmillMath.exactKey] as? Bool == true
                return TreadmillMath.Workout(id: $0.uuid.uuidString, start: $0.startDate, end: $0.endDate, ours: !exact && $0.sourceRevision.source == HKSource.default(),
                                             indoor: $0.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == true, exact: exact)
            }, TreadmillRecords.load())
            runs = found.filter { !match.hidden.contains($0.uuid.uuidString) }.map {
                var run = Self.summary($0)
                if let meters = match.meters[run.id] { run.meters = meters; run.sensorMeters = meters }
                return run
            }
            #else
            runs = found.map(Self.summary)
            #endif
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// `remember` keeps it in memory too, for runs you're looking at.
    func detail(for summary: RunSummary, remember: Bool = true) async throws -> RunDetail {
        if summary.isSample, let s = SampleRuns.all.first(where: { $0.id == summary.id }) { return s }
        if let known = details[summary.id] { return known }
        var detail: RunDetail
        if let saved = await RunFiles.load(summary) { detail = saved } else {
            guard let w = workouts[summary.id] else { throw CocoaError(.fileNoSuchFile) }
            detail = try await Self.read(w, summary, store)
        }
        if let meters = summary.sensorMeters { detail.numbers.meters = meters }
        // Don't remember a run without its route.
        if detail.awaitingRoute { awaiting.insert(summary.id); return detail }
        if awaiting.remove(summary.id) != nil && !detail.points.isEmpty { lateRoutes.insert(summary.id) }
        if remember {
            if details.count > 80 { details.removeAll() }
            details[summary.id] = detail
        }
        return detail
    }

    /// Reads a run from Health and saves it, if that hasn't been done yet.
    func prepare(_ summary: RunSummary) async {
        guard !summary.isSample, !RunFiles.has(summary.id), let w = workouts[summary.id] else { return }
        _ = try? await Self.read(w, summary, store)
    }

    /// Everything Health knows about one run. Runs off the main thread.
    nonisolated private static func read(_ w: HKWorkout, _ summary: RunSummary, _ store: HKHealthStore) async throws -> RunDetail {
        let mine = HKQuery.predicateForObjects(from: w)

        var locations: [CLLocation] = []
        let routes = try await HKSampleQueryDescriptor(predicates: [.workoutRoute(mine)], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
        for route in routes {
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) { locations.append(location) }
        }
        let points = locations
            .filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
            .sorted { $0.timestamp < $1.timestamp }
            .map { TrackPoint(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude, altitude: $0.altitude, time: $0.timestamp.timeIntervalSince(w.startDate)) }

        let perMinute = HKUnit.count().unitDivided(by: .minute())
        var found = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: mine)], sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
        // A treadmill run the app wrote has no heart rate of its own, so take what the Watch measured meanwhile.
        if found.isEmpty && w.sourceRevision.source == HKSource.default() {
            let during = HKQuery.predicateForSamples(withStart: w.startDate, end: w.endDate)
            found = try await HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: during)], sortDescriptors: [SortDescriptor(\.startDate)]
            ).result(for: store)
        }
        let beats = found.map { HeartSample(time: $0.startDate.timeIntervalSince(w.startDate), bpm: $0.quantity.doubleValue(for: perMinute)) }

        var n = RunNumbers()
        n.date = w.startDate
        n.meters = meters(w)
        n.seconds = w.duration
        n.heartRate = w.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?.doubleValue(for: perMinute)
            ?? (beats.isEmpty ? nil : beats.reduce(0) { $0 + $1.bpm } / Double(beats.count))
        n.calories = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        n.climb = (w.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter()) ?? RunMath.climb(points)
        n.gap = RunMath.gradeAdjusted(points, seconds: n.seconds, meters: n.meters)
        n.drift = RunMath.drift(points, heart: beats)
        if n.seconds > 0, let steps = await steps(from: w.startDate, to: w.endDate, in: store) { n.cadence = steps / (n.seconds / 60) }
        var detail = RunDetail(id: summary.id, name: summary.name, numbers: n, points: points, heart: beats)
        // The watch often sends the route, and sometimes heart rate, a little after the run itself.
        let indoor = w.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == true, noRoute = points.isEmpty && !indoor, age = Date.now.timeIntervalSince(w.endDate)
        detail.awaitingRoute = noRoute && age < 2 * 3600
        detail.settled = age > (noRoute ? 7 : 1) * 86_400
        if detail.settled { RunFiles.save(detail) }
        return detail
    }

    /// Asks Health for the total, so steps counted by both the watch and the phone aren't doubled.
    nonisolated private static func steps(from start: Date, to end: Date, in store: HKHealthStore) async -> Double? {
        let during = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: during), options: .cumulativeSum)
        return try? await query.result(for: store)?.sumQuantity()?.doubleValue(for: .count())
    }

    nonisolated static func summary(_ w: HKWorkout) -> RunSummary {
        RunSummary(id: w.uuid.uuidString, name: name(for: w), date: w.startDate, meters: meters(w), seconds: w.duration)
    }

    nonisolated private static func meters(_ w: HKWorkout) -> Double {
        w.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter()) ?? 0
    }

    nonisolated private static func name(for w: HKWorkout) -> String {
        if w.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == true { return "Treadmill run" }
        return switch Calendar.current.component(.hour, from: w.startDate) {
        case 4..<11: "Morning run"
        case 11..<14: "Lunch run"
        case 14..<17: "Afternoon run"
        case 17..<21: "Evening run"
        default: "Night run"
        }
    }
}
