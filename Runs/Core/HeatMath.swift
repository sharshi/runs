#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Working out a heat map: which runs belong together, which route is the usual one, and when each run is drawn.
enum HeatMath {
    struct Spot: Equatable { var lat, lon: Double }

    /// Groups places into areas about a city wide, the busiest first. Each area lists positions in `centers`.
    static func areas(_ centers: [Spot], reach: Double = 12_000) -> [[Int]] {
        var left = Array(centers.indices), out: [[Int]] = []
        while !left.isEmpty {
            // Start from the most crowded square, so the area settles where most of the runs are.
            let squares = Dictionary(grouping: left) { cell(centers[$0], 5000) }
            let start = squares.min { ($1.value.count, $0.value[0]) < ($0.value.count, $1.value[0]) }!.value
            let near = left.filter { meters(centers[$0], middle(start.map { centers[$0] })) < reach }
            let area = near.isEmpty ? start : near, taken = Set(area)
            out.append(area)
            left.removeAll { taken.contains($0) }
        }
        return out.sorted { ($1.count, $0[0]) < ($0.count, $1[0]) }
    }

    static func middle(_ s: [Spot]) -> Spot {
        Spot(lat: s.reduce(0) { $0 + $1.lat } / Double(max(1, s.count)), lon: s.reduce(0) { $0 + $1.lon } / Double(max(1, s.count)))
    }

    /// The route run most often: the run that stands for it, and every run that follows it.
    /// Direction doesn't matter, and a run may be cut short or a bit longer.
    static func usual(_ runs: [[Spot]]) -> (best: Int, runs: [Int])? {
        let size = 45.0, cells = runs.map { Set($0.map { cell($0, size) }) }
        // Which runs pass near each cell.
        var near: [Cell: [Int]] = [:]
        for (i, set) in cells.enumerated() {
            var wide = Set<Cell>()
            for c in set { for dy in -1...1 { for dx in -1...1 { wide.insert(Cell(x: c.x + dx, y: c.y + dy)) } } }
            for c in wide { near[c, default: []].append(i) }
        }
        let shared = cells.map { set -> [Int] in
            var n = [Int](repeating: 0, count: runs.count)
            for c in set { for j in near[c] ?? [] { n[j] += 1 } }
            return n
        }
        var best: (at: Int, runs: [Int], fit: Double)?
        for i in runs.indices where cells[i].count > 3 {
            var group: [Int] = [], fit = 0.0
            for j in runs.indices where cells[j].count > 3 {
                let mine = Double(shared[i][j]) / Double(cells[i].count), theirs = Double(shared[j][i]) / Double(cells[j].count)
                if max(mine, theirs) >= 0.85 && min(mine, theirs) >= 0.5 { group.append(j); fit += mine + theirs }
            }
            if best == nil || group.count > best!.runs.count || (group.count == best!.runs.count && fit > best!.fit) { best = (i, group, fit) }
        }
        guard let best, best.runs.count >= 3 else { return nil }
        return (best.at, best.runs)
    }

    /// When each run starts and how long it takes to draw. Slow at first so you see each one, then faster and faster.
    /// Any number of runs takes at most about `longest` seconds.
    static func schedule(_ count: Int, longest: Double = 15) -> (beats: [(start: Double, length: Double)], end: Double) {
        func gaps(_ least: Double) -> [Double] { (0..<count).map { max(least, 1.3 * pow(0.9, Double($0))) } }
        var least = 0.1
        if gaps(least).reduce(0, +) > longest { least = max(0.004, (longest - 12) / Double(count)) }
        var t = 0.0, beats: [(start: Double, length: Double)] = []
        // At full speed a few are drawn at once, so each can still be seen.
        for g in gaps(least) { beats.append((t, max(0.12, g))); t += g }
        return (beats, beats.map { $0.start + $0.length }.max() ?? 0)
    }

    /// The first part of a run that may be in several pieces.
    static func partial(_ pieces: [[CGPoint]], _ t: Double) -> [[CGPoint]] {
        var left = min(1, max(0, t)) * Double(pieces.reduce(0) { $0 + max(0, $1.count - 1) }), out: [[CGPoint]] = []
        for p in pieces where p.count > 1 {
            if left >= Double(p.count - 1) { out.append(p); left -= Double(p.count - 1); continue }
            let n = Int(left), f = left - Double(n)
            if left > 0 { out.append(Array(p[0...n]) + [CGPoint(x: p[n].x + (p[n + 1].x - p[n].x) * f, y: p[n].y + (p[n + 1].y - p[n].y) * f)]) }
            break
        }
        return out
    }

    struct Cell: Hashable { var x, y: Int }
    static func cell(_ s: Spot, _ size: Double) -> Cell {
        // Rows of whole degrees share a width, so nearby places always use the same grid.
        Cell(x: Int((s.lon * 111_320 * cos(s.lat.rounded() * .pi / 180) / size).rounded(.down)), y: Int((s.lat * 111_320 / size).rounded(.down)))
    }
    static func meters(_ a: Spot, _ b: Spot) -> Double { RunMath.meters(TrackPoint(lat: a.lat, lon: a.lon, altitude: 0, time: 0), TrackPoint(lat: b.lat, lon: b.lon, altitude: 0, time: 0)) }
}

enum Privacy {
    /// Places where at least three runs, and at least 1 in 20 of those in the same city, start or finish. Hiding each run's ends isn't enough when many are drawn together:
    /// the lines would stop in a ring around the front door. The circles sit on a fixed grid, so they don't point at it.
    static func busyEnds(_ ends: [HeatMath.Spot]) -> [HomeZone] {
        var out: [HomeZone] = [], left = ends
        // One circle per place, starting with the busiest.
        while let (a, count) = left.map({ a in (a, left.filter { HeatMath.meters(a, $0) < 100 }.count) }).max(by: { $0.1 < $1.1 }), count >= 3 {
            left.removeAll { HeatMath.meters(a, $0) < 100 }
            // Each run has two ends. Counted by city, so a second home you rarely run from is covered too.
            guard count * 40 >= ends.filter({ HeatMath.meters(a, $0) < 12_000 }).count else { continue }
            let c = HeatMath.cell(a, 200), lat = (Double(c.y) + 0.5) * 200 / 111_320
            let zone = HomeZone(lat: lat, lon: (Double(c.x) + 0.5) * 200 / (111_320 * cos(a.lat.rounded() * .pi / 180)), radius: 300)
            if !out.contains(zone) { out.append(zone) }
        }
        return out
    }
}
