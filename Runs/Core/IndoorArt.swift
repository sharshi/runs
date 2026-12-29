import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum IndoorShape: String, Codable, CaseIterable, Identifiable {
    case heart, track
    var id: String { rawValue }
    var name: String { self == .heart ? "Heart rate line" : "Track laps" }
}

/// A picture for runs with no GPS, such as treadmill runs. It's drawn from the run's own numbers and is laid out
/// exactly like a route, so the stats and border still wrap around it.
struct IndoorArt {
    var lines: [[CGPoint]]
    /// Drawn faintly: the part of the last lap you didn't finish.
    var guide: [[CGPoint]] = []
    /// Space between neighboring lines, so thick lines don't run together.
    var gap: Double?

    static func make(_ shape: IndoorShape, numbers n: RunNumbers, heart: [HeartSample], format: ImageFormat, metric: Bool) -> IndoorArt {
        if shape == .heart, let line = heartLine(heart, seconds: n.seconds, tall: format == .story ? 0.9 : format == .post ? 0.55 : 0.42) { return IndoorArt(lines: [line]) }
        return track(meters: n.meters, lap: metric ? 1000 : 1609.344, tall: format == .story ? 1.25 : format == .post ? 0.78 : 0.62)
    }

    /// Heart rate from start to finish, higher when your heart beat faster.
    private static func heartLine(_ samples: [HeartSample], seconds: Double, tall: Double) -> [CGPoint]? {
        let s = samples.filter { $0.bpm > 30 }.sorted { $0.time < $1.time }
        guard s.count >= 20, let a = s.first?.time, let b = s.last?.time, b - a > 120 else { return nil }
        let count = 90
        var sums = [Double](repeating: 0, count: count), hits = [Double](repeating: 0, count: count)
        for x in s { let i = min(count - 1, Int((x.time - a) / (b - a) * Double(count))); sums[i] += x.bpm; hits[i] += 1 }
        var level = [Double](), last = s[0].bpm
        for i in 0..<count { if hits[i] > 0 { last = sums[i] / hits[i] }; level.append(last) }
        let smooth = level.indices.map { i -> Double in
            let w = level[max(0, i - 2)...min(count - 1, i + 2)]
            return w.reduce(0, +) / Double(w.count)
        }
        guard let low = smooth.min(), let high = smooth.max() else { return nil }
        // A very even run should look even, not stretched into mountains.
        let span = max(high - low, 25), middle = (high + low) / 2
        return smooth.enumerated().map { i, v in CGPoint(x: Double(i) / Double(count - 1), y: tall * (0.5 - (v - middle) / span)) }
    }

    /// Lanes of a running track, one per mile or kilometer, from the outside in.
    private static func track(meters: Double, lap: Double, tall: Double) -> IndoorArt {
        var laps = meters > 0 ? meters / lap : 1
        while laps > 10 { laps /= 2 }
        let full = Int(laps + 0.005), part = laps - Double(full), lanes = full + (part > 0.02 ? 1 : 0)
        let gap = min(0.075, min(1, tall) * 0.36 / Double(max(1, lanes)))
        var art = IndoorArt(lines: [], gap: gap)
        for i in 0..<lanes {
            let edge = Double(i) * gap, lane = oval(inset: edge, width: 1, height: tall)
            if i < full { art.lines.append(lane + [lane[0]]) } else {
                let cut = max(2, Int(Double(lane.count) * part))
                art.lines.append(Array(lane[0..<cut])); art.guide.append(Array(lane[(cut - 1)...]) + [lane[0]])
            }
        }
        return art
    }

    /// Evenly spaced points around a stadium shape, clockwise from the middle of the top.
    private static func oval(inset: Double, width: Double, height: Double) -> [CGPoint] {
        let w = width - 2 * inset, h = height - 2 * inset, r = min(w, h) / 2, sx = w / 2 - r, sy = h / 2 - r
        let quarter = r * .pi / 2, total = 4 * quarter + 4 * sx + 4 * sy, count = 200
        return (0..<count).map { i in
            var d = total * Double(i) / Double(count)
            var x = 0.0, y = 0.0
            let turns: [(cx: Double, cy: Double, from: Double)] = [(sx, -sy, -.pi / 2), (sx, sy, 0), (-sx, sy, .pi / 2), (-sx, -sy, .pi)]
            let runs = [sx, 2 * sy, 2 * sx, 2 * sy, sx]
            for k in 0..<5 {
                if d <= runs[k] {
                    switch k {
                    case 0: x = d; y = -h / 2
                    case 1: x = w / 2; y = -sy + d
                    case 2: x = sx - d; y = h / 2
                    case 3: x = -w / 2; y = sy - d
                    default: x = -sx + d; y = -h / 2
                    }
                    break
                }
                d -= runs[k]
                if k < 4 {
                    if d <= quarter { let t = turns[k].from + d / r; x = turns[k].cx + r * cos(t); y = turns[k].cy + r * sin(t); break }
                    d -= quarter
                }
            }
            return CGPoint(x: width / 2 + x, y: height / 2 + y)
        }
    }
}
