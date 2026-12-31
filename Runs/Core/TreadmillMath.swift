import Foundation

// The treadmill sensor's math. The packets are described in treadmile/PROTOCOL.md.

/// What a Treadmile unit is mounted on. It matches `Profile` in the firmware.
enum MachineProfile: Int, CaseIterable {
    case treadmill, bike, rower

    /// The unit's Bluetooth name.
    var advertisedName: String {
        switch self {
        case .treadmill: "Treadmile"
        case .bike: "Treadmile Bike"
        case .rower: "Treadmile Rower"
        }
    }
    var title: String {
        switch self {
        case .treadmill: "Treadmill"
        case .bike: "Bike"
        case .rower: "Rower"
        }
    }
}

/// What the sensor says once a second.
struct TreadmillStatus: Equatable {
    var moving, active, simulated: Bool
    var profile: MachineProfile
    /// Idle minutes before the unit sleeps; 0 never does.
    var sleepMinutes: Int
    static let sleepChoices = [0, 1, 2, 5, 10, 15, 30, 60]
    var session, revolutions: Int
    /// Belt travel per pulse, in meters.
    var circumference: Double
    /// Seconds since this session began, and since the last pulse.
    var elapsed, idle: Double
    var movingSeconds: Double

    init(moving: Bool, active: Bool, simulated: Bool, session: Int, revolutions: Int, circumference: Double, elapsed: Double) {
        self.moving = moving; self.active = active; self.simulated = simulated
        profile = .treadmill; sleepMinutes = 0; idle = 0
        self.session = session; self.revolutions = revolutions; self.circumference = circumference
        self.elapsed = elapsed; movingSeconds = elapsed
    }

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 20, b[0] == 1 else { return nil }
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        moving = b[1] & 1 != 0; active = b[1] & 2 != 0; simulated = b[1] & 4 != 0
        profile = MachineProfile(rawValue: Int(b[1] >> 3 & 3)) ?? .treadmill
        sleepMinutes = Self.sleepChoices[Int(b[1] >> 5)]
        session = u16(2); revolutions = u32(4); circumference = Double(u16(8)) / 10_000
        elapsed = Double(u32(10)) / 1000; idle = Double(u32(14)) / 1000
        movingSeconds = Double(u16(18))
    }
}

/// Some of the 10 second pulse counts, sent when asked for.
struct TreadmillLogChunk: Equatable {
    var session, from, total: Int
    var counts: [Int]

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 6, b.count % 2 == 0 else { return nil }
        let words = stride(from: 0, to: b.count, by: 2).map { Int(b[$0]) | Int(b[$0 + 1]) << 8 }
        session = words[0]; from = words[1]; total = words[2]; counts = Array(words.dropFirst(3))
    }
}

enum TreadmillCommand {
    case circumference(meters: Double), reset(session: Int), log(from: Int), profile(MachineProfile), sleep(minutes: Int)

    var data: Data {
        let (code, value): (UInt8, Int) = switch self {
        case .circumference(let meters): (1, Int((meters * 10_000).rounded()))
        case .reset(let session): (2, session)
        case .log(let from): (3, from)
        case .profile(let machine): (4, machine.rawValue)
        case .sleep(let minutes): (5, minutes)
        }
        return Data([code, UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)])
    }
}

/// One treadmill run as the sensor measured it. Kept on the phone.
struct TreadmillRecord: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var session: Int
    var start, end: Date
    var revolutions: Int
    /// Belt travel for one pulse, in meters.
    var circumference: Double
    var movingSeconds: Double
    /// Pulses in each 10 seconds from the start.
    var counts: [Int]
    /// The Health workout the app wrote for it, if it did.
    var workout: String?
    /// Made up by demo mode. It's only ever kept in the app.
    var demo: Bool?

    static let bucket = 10.0
    var meters: Double { Double(revolutions) * circumference }

    struct Piece: Equatable { var start, end: Date; var meters: Double }

    /// Distance over time, one piece for every 10 seconds the belt moved.
    var pieces: [Piece] {
        counts.enumerated().compactMap { i, n in
            guard n > 0 else { return nil }
            let a = start.addingTimeInterval(Double(i) * Self.bucket)
            // The last piece stops with the run. Health needs each one to have some length.
            let b = min(a.addingTimeInterval(Self.bucket), max(end, a.addingTimeInterval(1)))
            return Piece(start: a, end: b, meters: Double(n) * circumference)
        }
    }

    /// When the belt stood still, to within 10 seconds.
    var pauses: [(from: Date, to: Date)] {
        var out: [(from: Date, to: Date)] = [], stopped: Int?
        for (i, n) in counts.enumerated() {
            if n == 0 { stopped = stopped ?? i } else if let s = stopped {
                out.append((start.addingTimeInterval(Double(s) * Self.bucket), start.addingTimeInterval(Double(i) * Self.bucket)))
                stopped = nil
            }
        }
        return out
    }

    /// The distance covered between two times, such as the start and end of a Watch workout.
    func meters(from: Date, to: Date) -> Double {
        pieces.reduce(0) { sum, p in
            let shared = min(p.end, to).timeIntervalSince(max(p.start, from)), length = p.end.timeIntervalSince(p.start)
            return shared > 0 ? sum + p.meters * min(1, shared / length) : sum
        }
    }
}

/// A made-up run, for trying Treadmile without a sensor: a walk that builds into an easy run.
enum TreadmillDemo {
    static let circumference = 0.16

    /// The speed climbs from 1.6 to 2.9 m/s over the first minute, then sways a little.
    static func meters(at t: Double) -> Double {
        let t = max(0, t)
        if t <= 60 { return 1.6 * t + 1.3 * t * t / 120 }
        return 135 + 2.9 * (t - 60) + 6 * (1 - cos((t - 60) / 20))
    }

    private static func pulses(at t: Double) -> Int { Int(meters(at: t) / circumference) }

    static func status(at t: Double) -> TreadmillStatus {
        let n = pulses(at: t)
        return TreadmillStatus(moving: n > 0, active: n > 0, simulated: true, session: 1, revolutions: n, circumference: circumference, elapsed: max(0, t))
    }

    /// Pulses in each 10 seconds up to `t`, as the sensor would log them.
    static func counts(at t: Double) -> [Int] {
        (0..<Int((max(0, t) / TreadmillRecord.bucket).rounded(.up))).map {
            pulses(at: min(t, Double($0 + 1) * TreadmillRecord.bucket)) - pulses(at: Double($0) * TreadmillRecord.bucket)
        }
    }
}

enum TreadmillMath {
    /// Belt travel per pulse in meters, from a distance you know and the pulses counted over it.
    static func circumference(meters: Double, pulses: Int) -> Double? {
        guard meters > 0, pulses >= 20 else { return nil }
        let c = meters / Double(pulses)
        return (0.01...2).contains(c) ? c : nil
    }

    /// The same, from the length of the belt loop and how many times a mark on it came round.
    static func circumference(beltMeters: Double, laps: Int, pulses: Int) -> Double? {
        circumference(meters: beltMeters * Double(laps), pulses: pulses)
    }

    /// A running workout in Health, as far as matching it to the sensor goes.
    struct Workout {
        var id: String; var start, end: Date; var ours, indoor: Bool
        /// Recorded by Treadmile on the Watch, so its distance is already the sensor's.
        var exact = false
    }

    /// Marks a workout in Health whose distance came straight from the sensor.
    static let exactKey = "TreadmileSensorDistance"

    private static func shared(_ a: Date, _ b: Date, _ c: Date, _ d: Date) -> Double { max(0, min(b, d).timeIntervalSince(max(a, c))) }

    /// Puts the sensor's distance on the Watch's treadmill workouts, and finds the app's own copies of them,
    /// so one run doesn't show twice.
    static func match(_ workouts: [Workout], _ records: [TreadmillRecord]) -> (meters: [String: Double], hidden: Set<String>) {
        var meters: [String: Double] = [:], hidden: Set<String> = []
        let records = records.filter { $0.demo != true }
        let others = workouts.filter { !$0.ours && $0.indoor }
        for w in others where !w.exact {
            // At least half of the workout has to be covered by the sensor, or it's left as the Watch had it.
            let covered = records.reduce(0) { $0 + shared(w.start, w.end, $1.start, $1.end) }
            let measured = records.reduce(0) { $0 + $1.meters(from: w.start, to: w.end) }
            if covered > 0, covered >= w.end.timeIntervalSince(w.start) / 2, measured > 0 { meters[w.id] = measured }
        }
        for mine in workouts where mine.ours {
            // Only hidden when the other one has nearly all of it.
            let length = mine.end.timeIntervalSince(mine.start)
            if others.contains(where: { ($0.exact || meters[$0.id] != nil) && shared(mine.start, mine.end, $0.start, $0.end) >= length * 0.8 }) { hidden.insert(mine.id) }
        }
        return (meters, hidden)
    }
}

/// Turns the sensor's running count into the distance and speed of one Watch workout. The count is kept by
/// the sensor, so anything covered while Bluetooth dropped out is picked up when it comes back.
struct TreadmillTally {
    private(set) var meters = 0.0
    /// Meters per second over the last few seconds. Zero while the belt stands still.
    private(set) var speed = 0.0
    /// The sensor's session being counted.
    private(set) var session: Int?
    /// The sensor's session held distance from before this workout, so it mustn't be cleared afterwards.
    private(set) var startedEarlier = false
    /// The sensor was pretending at some point, so none of this may be saved.
    private(set) var pretend = false
    private var revolutions = 0
    private var recent: [(elapsed: Double, meters: Double)] = []

    /// `sinceStart` is how long ago the workout began, in seconds.
    mutating func update(_ s: TreadmillStatus, sinceStart: Double) {
        // A bike or rower's turns are never a run.
        guard s.profile == .treadmill else { speed = 0; return }
        if s.simulated { pretend = true }
        guard s.active else { speed = 0; return }
        if s.session != session || s.revolutions < revolutions {
            // A session younger than the workout counts from zero; an older one only from here on.
            let new = s.elapsed <= sinceStart + 2
            if !new && session == nil { startedEarlier = true }
            revolutions = new ? 0 : s.revolutions
            session = s.session
            recent = []
        }
        meters += Double(s.revolutions - revolutions) * s.circumference
        revolutions = s.revolutions
        recent.append((s.elapsed, meters))
        recent.removeAll { s.elapsed - $0.elapsed > 8 }
        if s.moving, let first = recent.first, s.elapsed - first.elapsed >= 2 {
            speed = (meters - first.meters) / (s.elapsed - first.elapsed)
        } else { speed = 0 }
    }
}

/// Whether to write a workout of our own, when an Apple Watch may be recording the same run.
enum TreadmillSaving: String, CaseIterable {
    case unlessRecorded, always, never

    /// `recorded` means another app or the Watch already has a running workout for this time.
    /// If Treadmile on the Watch recorded it, a second one is never written, whatever the setting.
    func writes(recorded: Bool, byTreadmileWatch: Bool = false) -> Bool {
        if byTreadmileWatch { return false }
        return switch self {
        case .always: true
        case .never: false
        case .unlessRecorded: !recorded
        }
    }
}
