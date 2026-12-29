import Foundation

/// A stretch of road painted over by hand. Routes aren't drawn within `radius` meters of the line.
struct HiddenRoad: Codable, Equatable {
    var lats, lons: [Double]
    var radius: Double

    func contains(_ p: TrackPoint) -> Bool { distance(p) < radius }

    /// Meters from the middle of the paint.
    func distance(_ p: TrackPoint) -> Double {
        let up = 111_195.0, across = up * cos(p.lat * .pi / 180)
        func flat(_ i: Int) -> (x: Double, y: Double) { ((lons[i] - p.lon) * across, (lats[i] - p.lat) * up) }
        guard !lats.isEmpty, lats.count == lons.count else { return .infinity }
        var a = flat(0), best = hypot(a.x, a.y)
        for i in lats.indices.dropFirst() {
            let b = flat(i), dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy
            let t = l > 0 ? min(1, max(0, -(a.x * dx + a.y * dy) / l)) : 0
            best = min(best, hypot(a.x + dx * t, a.y + dy * t)); a = b
        }
        return best
    }
}

/// Everything you've chosen to keep off the pictures.
struct Hidden: Codable, Equatable {
    var home: HomeZone?
    var roads: [HiddenRoad] = []
    /// Leaves a stretch off each end of every run.
    var ends = true

    func painted(_ p: TrackPoint) -> Bool { roads.contains { $0.contains(p) } }

    /// The parts of a run that may be drawn. `seed` keeps the cut the same each time a run is opened.
    /// Where a run starts or finishes on a painted road, only the paint is cut: you've already said exactly what to hide there.
    func visible(_ track: [TrackPoint], seed: Int, trims: Bool = true) -> [[TrackPoint]] {
        guard track.count > 1 else { return [] }
        let near = reaching(track), pts = near.isEmpty ? track : Self.filled(track)
        func covered(_ p: TrackPoint) -> Bool { near.contains { $0.contains(p) } }
        var keep = pts.map { home?.contains($0) != true && !covered($0) }
        if ends && trims {
            let d = RunMath.distances(pts), total = d.last ?? 0, s = abs(seed % 1000)
            // Different lengths at each end, so the middle of the gap isn't the front door.
            var a = 120 + Double(s % 90), b = 230 + Double(s / 11 % 80)
            if s % 2 == 1 { swap(&a, &b) }
            let shrink = min(1, total / 4 / max(a, b)); a *= shrink; b *= shrink
            if covered(pts[0]) { a = 0 }
            if covered(pts[pts.count - 1]) { b = 0 }
            for i in pts.indices where d[i] < a || d[i] > total - b { keep[i] = false }
        }
        var out: [[TrackPoint]] = [], cur: [TrackPoint] = []
        for i in pts.indices { if keep[i] { cur.append(pts[i]) } else if !cur.isEmpty { out.append(cur); cur = [] } }
        if !cur.isEmpty { out.append(cur) }
        out = out.filter { $0.count > 1 }
        // Crumbs left between two cuts look like mistakes.
        let long = out.filter { (RunMath.distances($0).last ?? 0) >= 60 }
        return long.isEmpty ? out : long
    }

    /// The painted roads that come anywhere near this run.
    private func reaching(_ track: [TrackPoint]) -> [HiddenRoad] {
        guard !roads.isEmpty, let first = track.first else { return [] }
        var s = first.lat, n = first.lat, w = first.lon, e = first.lon
        for p in track { s = min(s, p.lat); n = max(n, p.lat); w = min(w, p.lon); e = max(e, p.lon) }
        return roads.filter { r in
            guard let a = r.lats.min(), let b = r.lats.max(), let c = r.lons.min(), let d = r.lons.max() else { return false }
            let up = r.radius / 111_195, side = up / max(0.05, cos(a * .pi / 180))
            return b + up > s && a - up < n && d + side > w && c - side < e
        }
    }

    /// Adds points so none are more than 6 m apart. A cut then ends where the paint does, and a line can't jump across it.
    private static func filled(_ p: [TrackPoint]) -> [TrackPoint] {
        var out = [p[0]]
        for (a, b) in zip(p, p.dropFirst()) {
            let n = max(1, Int((RunMath.meters(a, b) / 6).rounded(.up)))
            for i in 1...n {
                let t = Double(i) / Double(n)
                out.append(i == n ? b : TrackPoint(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t, altitude: a.altitude + (b.altitude - a.altitude) * t, time: a.time + (b.time - a.time) * t))
            }
        }
        return out
    }
}
