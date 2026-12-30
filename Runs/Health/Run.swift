import Foundation

/// One line in the run list.
struct RunSummary: Identifiable, Hashable {
    var id: String
    var name: String
    var date: Date
    var meters: Double
    var seconds: Double
    var isSample = false
    /// The treadmill sensor's distance, when it replaces what Health has.
    var sensorMeters: Double?
}

/// A run with its route and numbers loaded.
struct RunDetail: Identifiable {
    var id: String
    var name: String
    var numbers: RunNumbers
    var points: [TrackPoint]
    var heart: [HeartSample] = []
    var isSample = false
    /// The run just finished outdoors and its route hasn't reached the phone yet.
    var awaitingRoute = false
    /// Nothing more is expected from Health, so it can be saved.
    var settled = false

    /// Stays the same between launches, unlike hashValue.
    var seed: Int { id.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFFFF } }
}

/// Invented runs in Helsinki, for the simulator and for trying looks on different route shapes.
enum SampleRuns {
    private struct Item: Decodable { var name: String; var meters, pace, climb, hr, cadence, drift: Double; var points: [[Double]] }

    private static let treadmill: RunDetail = {
        var n = RunNumbers()
        n.date = Date(timeIntervalSinceNow: -86_400)
        n.meters = 5150; n.seconds = 1740; n.heartRate = 152; n.cadence = 171; n.calories = 340
        // Warm up, four harder efforts, cool down.
        let heart: [HeartSample] = (0...348).map { i -> HeartSample in
            let t = Double(i) * 5
            let warm: Double = 52 * (1 - exp(-t / 160))
            let phase: Double = (t - 400) / 1100 * 8 * Double.pi - Double.pi / 2
            let effort: Double = t > 400 && t < 1500 ? 9 * sin(phase) : 0
            let cool: Double = max(0, t - 1500) * 0.09
            return HeartSample(time: t, bpm: 100 + warm + effort - cool)
        }
        return RunDetail(id: "sample-treadmill", name: "Treadmill run", numbers: n, points: [], heart: heart, isSample: true)
    }()

    static let summaries: [RunSummary] = all.map { RunSummary(id: $0.id, name: $0.name, date: $0.numbers.date, meters: $0.numbers.meters, seconds: $0.numbers.seconds, isSample: true) }

    static let all: [RunDetail] = {
        guard let url = Bundle.main.url(forResource: "SampleRuns", withExtension: "json"),
              let data = try? Data(contentsOf: url), let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return [treadmill] + items.enumerated().map { i, x in
            var n = RunNumbers()
            n.date = Date(timeIntervalSinceNow: -Double(i + 1) * 3 * 86_400)
            n.meters = x.meters
            n.seconds = x.meters * x.pace / 1609.344
            n.gap = (x.pace - x.climb / (x.meters / 1609.344) * 0.22) / 1609.344
            n.climb = x.climb / 3.28084
            n.heartRate = x.hr; n.cadence = x.cadence; n.drift = x.drift
            n.calories = x.meters / 1609.344 * 104
            let step = n.seconds / Double(max(1, x.points.count - 1))
            return RunDetail(id: "sample-\(i)", name: x.name, numbers: n,
                             points: x.points.enumerated().map { TrackPoint(lat: $1[0], lon: $1[1], altitude: 0, time: Double($0) * step) }, isSample: true)
        }
    }()

    /// A made-up year for trying the heat map: the same few routes many times, a little different each time.
    static func manyTimes(_ runs: [RunDetail]) -> [RunDetail] {
        var random = SeededGenerator(5)
        let year = Calendar.current.dateInterval(of: .year, for: runs.first?.numbers.date ?? .now) ?? DateInterval(start: .now, duration: 1)
        let span = min(year.duration, max(86_400, Date.now.timeIntervalSince(year.start)))
        let times = runs.flatMap { Array(repeating: $0, count: $0.name == "Bay lap" ? 18 : 6) }.shuffled(using: &random)
        return times.enumerated().map { i, run in
            var r = run
            r.id = "\(run.id)-\(i)"
            r.numbers.date = year.start.addingTimeInterval(span * (Double(i) + 0.5) / Double(times.count))
            if run.name != "Bay lap", Double.random(in: 0..<1, using: &random) < 0.35 {
                let part = Double.random(in: 0.45...0.8, using: &random)
                r.points = Array(r.points.prefix(Int(Double(r.points.count) * part))); r.numbers.meters *= part
            }
            // GPS never draws the same street twice in the same place.
            let a = Double.random(in: 0..<6.28, using: &random), b = Double.random(in: 0..<6.28, using: &random)
            for j in r.points.indices { r.points[j].lat += 8 * sin(Double(j) / 9 + a) / 111_320; r.points[j].lon += 8 * cos(Double(j) / 7 + b) / 55_660 }
            return r
        }
    }
}
