import Foundation

struct TrackPoint: Codable, Equatable { var lat, lon, altitude, time: Double }   // meters, seconds from the start
struct HeartSample: Codable, Equatable { var time, bpm: Double }

enum StatKind: String, Codable, CaseIterable, Identifiable {
    case distance, time, pace, gap, climb, heartRate, cadence, drift, efficiency, calories, date
    var id: String { rawValue }
    var label: String {
        switch self {
        case .distance: "Distance"
        case .time: "Time"
        case .pace: "Pace"
        case .gap: "Hill-adjusted pace"
        case .climb: "Climb"
        case .heartRate: "Heart rate"
        case .cadence: "Cadence"
        case .drift: "HR drift"
        case .efficiency: "Efficiency"
        case .calories: "Calories"
        case .date: "Date"
        }
    }
}

/// Everything the image can print about one run. A missing value simply isn't drawn.
struct RunNumbers: Equatable, Codable {
    var date = Date()
    var meters = 0.0
    var seconds = 0.0
    var gap: Double?          // seconds per meter
    var climb: Double?        // meters
    var heartRate: Double?
    var cadence: Double?
    var drift: Double?        // percent
    var calories: Double?

    func text(_ k: StatKind, metric: Bool = false) -> (value: String, unit: String)? {
        let unitLength = metric ? 1000 : 1609.344, per = metric ? "/km" : "/mi"
        switch k {
        case .distance: return meters > 0 ? (String(format: "%.2f", meters / unitLength), metric ? "km" : "mi") : nil
        case .time: return seconds > 0 ? (Self.clock(seconds), "") : nil
        case .pace: return meters > 0 && seconds > 0 ? (Self.clock(seconds / meters * unitLength), per) : nil
        case .gap: return gap.map { (Self.clock($0 * unitLength), per) }
        case .climb: return climb.map { metric ? ("\(Int($0.rounded()))", "m") : ("\(Int(($0 * 3.28084).rounded()))", "ft") }
        case .heartRate: return heartRate.map { ("\(Int($0.rounded()))", "bpm") }
        case .cadence: return cadence.map { ("\(Int($0.rounded()))", "spm") }
        case .drift: return drift.map { (String(format: "%.1f%%", $0), "") }
        case .efficiency:
            guard let hr = heartRate, hr > 0, seconds > 0, meters > 0 else { return nil }
            return (String(format: "%.2f", meters / (seconds / 60) / hr), "m/beat")
        case .calories: return calories.map { ("\(Int($0.rounded()))", "cal") }
        case .date:
            let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("MMMd")
            return (f.string(from: date), "")
        }
    }

    static func clock(_ s: Double) -> String {
        let t = Int(s.rounded()), h = t / 3600, m = t % 3600 / 60, sec = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

enum RunMath {
    static func meters(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        let r = 6_371_000.0, p = Double.pi / 180
        let h = pow(sin((b.lat - a.lat) * p / 2), 2) + cos(a.lat * p) * cos(b.lat * p) * pow(sin((b.lon - a.lon) * p / 2), 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    static func distances(_ pts: [TrackPoint]) -> [Double] {
        var out = [Double](), d = 0.0
        for i in pts.indices { if i > 0 { d += meters(pts[i - 1], pts[i]) }; out.append(d) }
        return out
    }

    /// Pace with hills evened out, in seconds per meter of flat running at the same effort.
    /// Uses Minetti's energy cost of running on slopes, on altitude smoothed over 55 m because GPS altitude is noisy.
    static func gradeAdjusted(_ pts: [TrackPoint], seconds: Double, meters total: Double) -> Double? {
        let d = distances(pts)
        guard let end = d.last, end > 200, total > 0, seconds > 0 else { return nil }
        let step = 5.0, count = Int(end / step)
        var alt = [Double](), j = 0
        for i in 0..<count {
            let x = Double(i) * step
            while j < d.count - 2 && d[j + 1] < x { j += 1 }
            let span = d[j + 1] - d[j], t = span > 0 ? min(1, max(0, (x - d[j]) / span)) : 0
            alt.append(pts[j].altitude + (pts[j + 1].altitude - pts[j].altitude) * t)
        }
        let smooth = alt.indices.map { i -> Double in
            var s = 0.0
            for k in -5...5 { s += alt[min(alt.count - 1, max(0, i + k))] }
            return s / 11
        }
        func cost(_ g: Double) -> Double { (((155.4 * g - 30.4) * g - 43.3) * g + 46.3) * g * g + 19.5 * g + 3.6 }
        var ratio = 0.0
        for i in smooth.indices {
            let a = max(0, i - 1), b = min(smooth.count - 1, i + 1)
            let g = min(0.3, max(-0.3, (smooth[b] - smooth[a]) / (Double(max(1, b - a)) * step)))
            ratio += cost(g) / 3.6
        }
        return seconds / (total * ratio / Double(smooth.count))
    }

    /// Aerobic decoupling: how much speed per heartbeat fell from the first half to the second, in percent.
    static func drift(_ pts: [TrackPoint], heart: [HeartSample]) -> Double? {
        guard let a = pts.first?.time, let b = pts.last?.time, b - a > 600 else { return nil }
        let mid = (a + b) / 2, d = distances(pts)
        guard let m = pts.firstIndex(where: { $0.time >= mid }), m > 0, m < pts.count - 1 else { return nil }
        let h1 = heart.filter { $0.time >= a && $0.time < mid }.map(\.bpm), h2 = heart.filter { $0.time >= mid && $0.time <= b }.map(\.bpm)
        guard h1.count > 9, h2.count > 9 else { return nil }
        let e1 = d[m] / (pts[m].time - a) / (h1.reduce(0, +) / Double(h1.count))
        let e2 = (d[d.count - 1] - d[m]) / (b - pts[m].time) / (h2.reduce(0, +) / Double(h2.count))
        return e1 > 0 ? (e1 - e2) / e1 * 100 : nil
    }

    /// Fallback when Health has no climb figure.
    static func climb(_ pts: [TrackPoint]) -> Double? {
        guard pts.count > 20 else { return nil }
        var total = 0.0, last: Double?
        for i in pts.indices {
            let w = pts[max(0, i - 5)...min(pts.count - 1, i + 5)], s = w.reduce(0) { $0 + $1.altitude } / Double(w.count)
            if let l = last { if s > l { total += s - l } }
            last = s
        }
        return total
    }
}

/// Keeps your address off the picture.
struct HomeZone: Codable, Equatable {
    /// Center of the hidden circle. Deliberately not the home itself, so the hole in the line doesn't point at it.
    var lat, lon, radius: Double

    static func around(lat: Double, lon: Double, radius: Double) -> HomeZone {
        let angle = Double.random(in: 0..<(2 * .pi)), away = Double.random(in: 0.25...0.6) * radius
        return HomeZone(lat: lat + away * cos(angle) / 111_320, lon: lon + away * sin(angle) / (111_320 * cos(lat * .pi / 180)), radius: radius)
    }
    func contains(_ p: TrackPoint) -> Bool { RunMath.meters(p, TrackPoint(lat: lat, lon: lon, altitude: 0, time: 0)) < radius }
}
