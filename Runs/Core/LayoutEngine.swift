import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Decides where the route and every stat go. No UIKit or MapKit here, so it can be tested on its own.
/// All positions are in image pixels (1080 wide) with y pointing down.
struct LayoutOptions: Equatable {
    var canvas = CGSize(width: 1080, height: 1350)
    /// Distance from the image edge to the border line.
    var borderInset = 50.0
    var cornerRadius = 30.0
    /// Distance from the border to the stats.
    var padding = 62.0
    /// The route may cross the border, but never gets closer to the image edge than this.
    var routeMargin = 30.0
    /// Space kept between the route and any stat.
    var clearance = 44.0
    /// How close the route comes before the border opens. Ignored when there is no border.
    var borderGap = 40.0
    var hasBorder = true
    /// 0 lets stats group wherever the route ends up biggest; 1 strongly prefers above and below.
    var spread = 1.0
    /// Where Apple puts the Maps logo. It has to stay readable, so the border opens around it and the route and stats keep off.
    var logo: CGRect?
}

struct StatBox: Equatable { var id: String; var size: CGSize }
struct Placement: Equatable { var id: String; var rect: CGRect }

struct BorderPath: Equatable {
    var outline: [CGPoint]
    /// nil means the border is unbroken.
    var pieces: [[CGPoint]]?
    var hiddenShare: Double
}

struct ImageLayout: Equatable {
    /// image = route point * scale + offset
    var scale: Double
    var offset: CGPoint
    var stats: [Placement]
    var border: BorderPath

    func place(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + offset.x, y: p.y * scale + offset.y) }
}

enum LayoutEngine {
    private struct Plan { var rects: [Placement]; var penalty: Double }
    private struct Spot: Hashable { var x, y, w, h, zoom: Int }
    private struct Fit { var plan: Plan; var scale: Double; var offset: CGPoint; var score: Double }

    /// Returns nil when the stats can't fit clear of the route. Callers then try smaller type.
    static func solve(route: [[CGPoint]], lead: StatBox?, rest: [StatBox], options: LayoutOptions) -> ImageLayout? {
        // A few long routes only fit if they may touch the logo.
        solve(route, lead, rest, options, avoiding: options.logo) ?? (options.logo == nil ? nil : solve(route, lead, rest, options, avoiding: nil))
    }

    private static func solve(_ segments: [[CGPoint]], _ lead: StatBox?, _ rest: [StatBox], _ o: LayoutOptions, avoiding logo: CGRect?) -> ImageLayout? {
        let segs = segments.filter { $0.count > 1 }
        let all = segs.flatMap { $0 }
        guard let first = all.first else { return nil }
        var x0 = first.x, x1 = first.x, y0 = first.y, y1 = first.y
        for p in all { x0 = min(x0, p.x); x1 = max(x1, p.x); y0 = min(y0, p.y); y1 = max(y1, p.y) }
        let bw = Double(max(x1 - x0, 1e-6)), bh = Double(max(y1 - y0, 1e-6))
        let W = Double(o.canvas.width), H = Double(o.canvas.height), m = o.routeMargin, c = o.clearance
        let length: Double = segs.reduce(0.0) { $0 + pathLength($1) }
        guard length > 0 else { return nil }
        let q = segs.flatMap { walk($0.map { CGPoint(x: $0.x - x0, y: $0.y - y0) }, every: length / 200) }
        let top = min((W - 2 * m) / bw, (H - 2 * m) / bh)
        var zooms: [Double] = []
        var z = 1.0
        while z > 0.24 { zooms.append(z); z -= 0.04 }

        // For each spot and zoom: which of the 11 x 11 map positions keep the route clear of it.
        var seen: [Spot: [Bool]] = [:]
        func free(_ r: CGRect, _ zi: Int, _ c: Double) -> [Bool] {
            let key = Spot(x: Int(r.minX), y: Int(r.minY), w: Int(r.width), h: Int(r.height), zoom: zi)
            if let hit = seen[key] { return hit }
            let s = top * zooms[zi], fx = W - 2 * m - bw * s, fy = H - 2 * m - bh * s
            var ok = [Bool](repeating: true, count: 121)
            for u in 0...10 { for v in 0...10 {
                let ox: Double = m + fx * Double(u) / 10, oy: Double = m + fy * Double(v) / 10
                let ax: Double = (Double(r.minX) - c - ox) / s, bx: Double = (Double(r.maxX) + c - ox) / s
                let ay: Double = (Double(r.minY) - c - oy) / s, by: Double = (Double(r.maxY) + c - oy) / s
                for p in q {
                    let x = Double(p.x), y = Double(p.y)
                    if x > ax && x < bx && y > ay && y < by { ok[u * 11 + v] = false; break }
                }
            } }
            seen[key] = ok
            return ok
        }

        var fits: [Fit] = []
        var bestScore = -1.0
        for plan in plans(lead: lead, rest: rest, options: o) {
            if let logo, plan.rects.contains(where: { $0.rect.intersects(logo) }) { continue }
            for zi in zooms.indices {
                if zooms[zi] - plan.penalty < bestScore - 0.1 { break }
                var ok = logo.map { free($0, zi, 22) } ?? [Bool](repeating: true, count: 121), any = ok.contains(true)
                if !any { continue }
                for r in plan.rects {
                    let f = free(r.rect, zi, c)
                    any = false
                    for j in 0..<121 { ok[j] = ok[j] && f[j]; any = any || ok[j] }
                    if !any { break }
                }
                if !any { continue }
                var best = (d: Int.max, u: 0, v: 0)
                for j in 0..<121 where ok[j] {
                    let u = j / 11, v = j % 11, d = (u - 5) * (u - 5) + (v - 5) * (v - 5)
                    if d < best.d { best = (d, u, v) }
                }
                let s = top * zooms[zi]
                let score = zooms[zi] - plan.penalty - Double(best.d) * 0.002
                let ox: Double = m + (W - 2 * m - bw * s) * Double(best.u) / 10
                let oy: Double = m + (H - 2 * m - bh * s) * Double(best.v) / 10
                fits.append(Fit(plan: plan, scale: s, offset: CGPoint(x: ox, y: oy), score: score))
                bestScore = max(bestScore, score)
                break
            }
        }

        // Among the best fits, prefer the one that opens the border least.
        let order = fits.indices.sorted { fits[$0].score != fits[$1].score ? fits[$0].score > fits[$1].score : $0 < $1 }
        var winner: (Fit, BorderPath, Double)?
        for i in order.prefix(14) {
            let f = fits[i]
            let near = segs.flatMap { s in
                walk(s.map { CGPoint(x: ($0.x - x0) * f.scale + f.offset.x, y: ($0.y - y0) * f.scale + f.offset.y) }, every: 8)
            }
            let b = border(around: near, options: o)
            let total = f.score - b.hiddenShare * 0.35 - Double(max(0, (b.pieces?.count ?? 0) - 3)) * 0.05
            if winner == nil || total > winner!.2 { winner = (f, b, total) }
        }
        guard let (f, b, _) = winner else { return nil }
        return ImageLayout(scale: f.scale, offset: CGPoint(x: f.offset.x - x0 * f.scale, y: f.offset.y - y0 * f.scale),
                           stats: f.plan.rects, border: b)
    }

    // MARK: Stat arrangements

    /// Every way to spread the stats: beside the lead, along the opposite edge, and down either side.
    private static func plans(lead: StatBox?, rest cs: [StatBox], options o: LayoutOptions) -> [Plan] {
        guard let he = lead else { return [Plan(rects: [], penalty: 0)] }
        let inset = o.borderInset + o.padding, n = cs.count, G = 44.0
        let L0 = inset, R0 = o.canvas.width - inset, T0 = inset, B0 = o.canvas.height - inset
        let st = (cs.map(\.size.height).max() ?? 0) + G
        func put(_ b: StatBox, _ x: Double, _ y: Double) -> Placement { Placement(id: b.id, rect: CGRect(origin: CGPoint(x: x, y: y), size: b.size)) }
        func row(_ l: [StatBox], _ y: Double, _ left: Bool) -> [Placement]? {
            if l.isEmpty { return [] }
            if l.count == 1 { return [put(l[0], left ? L0 : R0 - l[0].size.width, y)] }
            let g = (R0 - L0 - l.reduce(0) { $0 + $1.size.width }) / Double(l.count - 1)
            if g < 50 { return nil }
            var x = L0
            return l.map { let p = put($0, x, y); x += $0.size.width + g; return p }
        }
        func column(_ l: [StatBox], _ left: Bool, _ y: Double) -> [Placement] {
            let x = left ? L0 : R0 - (l.map(\.size.width).max() ?? 0)
            return l.enumerated().map { put($1, x, y + Double($0) * st) }
        }
        var out: [Plan] = []
        for up in [true, false] { for leadLeft in [true, false] { for t in 0...min(3, n) { for e in 0...min(8, n - t) { for l in 0...min(4, n - t - e) {
            let r = n - t - e - l
            if r > 4 { continue }
            // Reading order follows the page: whatever is higher up comes earlier in the chosen order.
            var queue = cs[...]
            func take(_ k: Int) -> [StatBox] { let a = Array(queue.prefix(k)); queue = queue.dropFirst(k); return a }
            let near, lf, rt, far: [StatBox]
            if up { near = take(t); lf = take(l); rt = take(r); far = take(e) } else { far = take(e); lf = take(l); rt = take(r); near = take(t) }
            let hy = up ? T0 : B0 - he.size.height
            let h = put(he, leadLeft ? L0 : R0 - he.size.width, hy)

            var nears: [[Placement]] = []
            if t == 0 { nears.append([]) } else {
                let w = near.reduce(0) { $0 + $1.size.width } + 56 * Double(t - 1)
                if w + he.size.width + 60 <= R0 - L0 {
                    var x = leadLeft ? R0 - w : L0
                    nears.append(near.map { let p = put($0, x, hy + he.size.height - $0.size.height); x += $0.size.width + 56; return p })
                }
                if t > 1 { nears.append(column(near, !leadLeft, up ? T0 : B0 - Double(t) * st + G)) }
            }
            var fars: [[Placement]] = []
            if e == 0 { fars.append([]) } else {
                let shapes: [[Int]] = e == 4 ? [[4], [2, 2]] : e < 4 ? [[e]] : [[(e + 1) / 2, e / 2]]
                for shape in shapes { for left in e == 1 ? [true, false] : [true] {
                    var rows: [[Placement]] = [], k = 0, ok = true
                    for (j, count) in shape.enumerated() {
                        let y = up ? B0 - Double(shape.count - j) * st + G : T0 + Double(j) * st
                        guard let line = row(Array(far[k..<k + count]), y, left) else { ok = false; break }
                        rows.append(line); k += count
                    }
                    if !ok { continue }
                    if rows.count == 2, rows[0].count == rows[1].count {
                        for x in 1..<rows[0].count {
                            let edge = min(rows[0][x].rect.minX, rows[1][x].rect.minX)
                            rows[0][x].rect.origin.x = edge; rows[1][x].rect.origin.x = edge
                        }
                    }
                    fars.append(rows.flatMap { $0 })
                } }
            }
            for N in nears { for F in fars {
                let upper = up ? [h] + N : F, lower = up ? F : [h] + N
                let topEdge = max(T0 - 70, upper.map(\.rect.maxY).max() ?? -.infinity)
                let bottomEdge = min(B0 + 70, lower.map(\.rect.minY).min() ?? .infinity)
                for v in l + r > 0 ? [0, 0.5, 1] : [0.0] {
                    func start(_ k: Int) -> Double? {
                        if k == 0 { return 0 }
                        let a = topEdge + 70, b = bottomEdge - 70 - (Double(k) * st - G)
                        return b < a ? nil : a + (b - a) * v
                    }
                    guard let yl = start(l), let yr = start(r) else { continue }
                    let all = [h] + N + F + column(lf, true, yl) + column(rt, false, yr)
                    if collides(all) { continue }
                    let mid = l + r
                    var pen = 0.0
                    if !up { pen += 0.07 }
                    if n > 0 && e == 0 { pen += 0.25 * o.spread }
                    if n > 2 && t == 0 { pen += 0.03 }
                    if e == 1 && n > 1 { pen += 0.05 }
                    if e > 4 { pen += 0.05 }
                    if l > 0 && r > 0 { pen += 0.02 }
                    if mid > 0 { pen += 0.03 + 0.012 * Double(mid) + (v == 0.5 ? 0 : 0.01) }
                    out.append(Plan(rects: all, penalty: pen))
                }
            } }
        } } } } }
        return out.enumerated().sorted { ($0.element.penalty, $0.offset) < ($1.element.penalty, $1.offset) }.map(\.element)
    }

    private static func collides(_ a: [Placement]) -> Bool {
        for i in a.indices { for j in 0..<i {
            let p = a[i].rect, q = a[j].rect
            if p.minX < q.maxX + 44 && q.minX < p.maxX + 44 && p.minY < q.maxY + 30 && q.minY < p.maxY + 30 { return true }
        } }
        return false
    }

    // MARK: Smart border

    /// Works like an underline that skips the tail of a "g": the frame opens wherever the route comes close.
    static func border(around route: [CGPoint], options o: LayoutOptions) -> BorderPath {
        let f = outline(o)
        guard o.hasBorder else { return BorderPath(outline: f, pieces: nil, hiddenShare: 0) }
        let g2 = o.borderGap * o.borderGap, logo = o.logo?.insetBy(dx: -16, dy: -16)
        let near = f.map { p in logo?.contains(p) == true || route.contains { ($0.x - p.x) * ($0.x - p.x) + ($0.y - p.y) * ($0.y - p.y) < g2 } }
        guard let s = near.firstIndex(of: true) else { return BorderPath(outline: f, pieces: nil, hiddenShare: 0) }
        var pieces: [[CGPoint]] = [], cur: [CGPoint] = []
        for j in 0...f.count {
            let i = (s + j) % f.count
            if j < f.count && !near[i] { cur.append(f[i]) } else {
                // Leftover slivers look like mistakes, so only keep pieces about 120 px or longer.
                if cur.count > 40 { pieces.append(cur) }
                cur = []
            }
        }
        return BorderPath(outline: f, pieces: pieces, hiddenShare: 1 - Double(pieces.reduce(0) { $0 + $1.count }) / Double(f.count))
    }

    /// The rounded frame as closely spaced points, starting at the top center.
    private static func outline(_ o: LayoutOptions) -> [CGPoint] {
        let a = o.borderInset, b = a, c = o.canvas.width - a, d = o.canvas.height - a, r = max(o.cornerRadius, 0.5), W = o.canvas.width
        var p: [CGPoint] = []
        func line(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double) {
            let n = Int((hypot(x2 - x, y2 - y) / 3).rounded())
            for i in 0..<max(n, 1) { let t = Double(i) / Double(max(n, 1)); p.append(CGPoint(x: x + (x2 - x) * t, y: y + (y2 - y) * t)) }
        }
        func arc(_ x: Double, _ y: Double, _ s: Double) {
            let n = max(2, Int((r * .pi / 2 / 3).rounded()))
            for i in 0..<n { let t = s + .pi / 2 * Double(i) / Double(n); p.append(CGPoint(x: x + r * cos(t), y: y + r * sin(t))) }
        }
        line(W / 2, b, c - r, b); arc(c - r, b + r, -.pi / 2); line(c, b + r, c, d - r); arc(c - r, d - r, 0)
        line(c - r, d, a + r, d); arc(a + r, d - r, .pi / 2); line(a, d - r, a, b + r); arc(a + r, b + r, .pi)
        line(a + r, b, W / 2, b)
        return p
    }

    // MARK: Helpers

    static func pathLength(_ p: [CGPoint]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }

    /// The same line, re-sampled at even spacing.
    static func walk(_ p: [CGPoint], every d: Double) -> [CGPoint] {
        guard let first = p.first, let last = p.last, d > 0 else { return p }
        var out = [first], need = d
        for i in p.indices.dropFirst() {
            var a = p[i - 1]
            let b = p[i]
            var l = hypot(b.x - a.x, b.y - a.y)
            while l >= need {
                let t = need / l
                a = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                out.append(a); l -= need; need = d
            }
            need -= l
        }
        out.append(last)
        return out
    }
}
