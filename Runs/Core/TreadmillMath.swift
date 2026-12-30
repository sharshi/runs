import Foundation

// The treadmill sensor's math. The packets are described in treadmill-sensor/PROTOCOL.md.

/// What the sensor says once a second.
struct TreadmillStatus: Equatable {
    var moving, active, simulated: Bool
    var session, revolutions: Int
    var circumferenceMm: Int
    /// Seconds since this session began, and since the last pulse.
    var elapsed, idle: Double
    var movingSeconds: Double

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 20, b[0] == 1 else { return nil }
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        moving = b[1] & 1 != 0; active = b[1] & 2 != 0; simulated = b[1] & 4 != 0
        session = u16(2); revolutions = u32(4); circumferenceMm = u16(8)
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
    case circumference(mm: Int), reset(session: Int), log(from: Int)

    var data: Data {
        let (code, value): (UInt8, Int) = switch self {
        case .circumference(let mm): (1, mm)
        case .reset(let session): (2, session)
        case .log(let from): (3, from)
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
    struct Workout { var id: String; var start, end: Date; var ours, indoor: Bool }

    private static func shared(_ a: Date, _ b: Date, _ c: Date, _ d: Date) -> Double { max(0, min(b, d).timeIntervalSince(max(a, c))) }

    /// Puts the sensor's distance on the Watch's treadmill workouts, and finds the app's own copies of them,
    /// so one run doesn't show twice.
    static func match(_ workouts: [Workout], _ records: [TreadmillRecord]) -> (meters: [String: Double], hidden: Set<String>) {
        var meters: [String: Double] = [:], hidden: Set<String> = []
        let others = workouts.filter { !$0.ours && $0.indoor }
        for w in others {
            // At least half of the workout has to be covered by the sensor, or it's left as the Watch had it.
            let covered = records.reduce(0) { $0 + shared(w.start, w.end, $1.start, $1.end) }
            let measured = records.reduce(0) { $0 + $1.meters(from: w.start, to: w.end) }
            if covered > 0, covered >= w.end.timeIntervalSince(w.start) / 2, measured > 0 { meters[w.id] = measured }
        }
        for mine in workouts where mine.ours {
            // Only hidden when the other one has nearly all of it.
            let length = mine.end.timeIntervalSince(mine.start)
            if others.contains(where: { meters[$0.id] != nil && shared(mine.start, mine.end, $0.start, $0.end) >= length * 0.8 }) { hidden.insert(mine.id) }
        }
        return (meters, hidden)
    }
}

/// Whether to write a workout of our own, when an Apple Watch may be recording the same run.
enum TreadmillSaving: String, CaseIterable {
    case unlessRecorded, always, never

    /// `recorded` means another app or the Watch already has a running workout for this time.
    func writes(recorded: Bool) -> Bool {
        switch self {
        case .always: true
        case .never: false
        case .unlessRecorded: !recorded
        }
    }
}
