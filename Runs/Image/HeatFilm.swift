import AVFoundation
import MapKit
import UIKit

/// One run, ready for a film: only the parts that may be shown.
struct HeatRun: Sendable {
    var date: Date
    var meters, seconds: Double
    /// Drawn in the recap when there's no route, such as for treadmill runs.
    var art: [[CGPoint]] = []
    var pieces: [[HeatMath.Spot]]
}

/// Draws every run in an area onto one map, one after another, until the streets you run most glow. Saves it as a video while showing it.
struct HeatFilm: Sendable {
    /// Oldest first.
    var runs: [HeatRun]
    var usual: (best: Int, runs: [Int])?
    /// The line at the end, such as "in Helsinki in 2026".
    var place: String
    var wholeYear: Bool
    var metric: Bool
    var theme: HeatTheme
    private var look: ImageStyle { theme.look }

    // MARK: Map

    /// A map, and how to place things on it.
    struct Ground: @unchecked Sendable {
        var image: CGImage?
        var rect: MKMapRect
        var scale: Double { Film.size.width / rect.width }
        func place(_ s: HeatMath.Spot) -> CGPoint {
            let p = MKMapPoint(CLLocationCoordinate2D(latitude: s.lat, longitude: s.lon))
            return CGPoint(x: (p.x - rect.minX) * scale, y: (p.y - rect.minY) * scale)
        }
        func place(_ r: HeatRun) -> [[CGPoint]] { r.pieces.map { $0.map(place) } }
    }

    /// The part of the world that fills the picture when `pieces` fit inside `area`. A few faraway bits may run off the edge.
    static func frame(_ pieces: [[HeatMath.Spot]], in area: CGRect, spare: Double) -> MKMapRect {
        let points = pieces.joined().map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)) }
        let x = points.map(\.x).sorted(), y = points.map(\.y).sorted(), cut = Int(Double(x.count) * spare)
        let a = MKMapPoint(x: x[cut], y: y[cut]), b = MKMapPoint(x: x[x.count - 1 - cut], y: y[y.count - 1 - cut])
        // At least 800 m across, so a single lap doesn't fill the screen.
        let least = 800 * MKMapPointsPerMeterAtLatitude(a.coordinate.latitude)
        let s = min(area.width / max(least, b.x - a.x), area.height / max(least, b.y - a.y))
        return MKMapRect(x: (a.x + b.x) / 2 - area.midX / s, y: (a.y + b.y) / 2 - area.midY / s, width: Film.size.width / s, height: Film.size.height / s)
    }

    /// Without a connection the film is drawn on the plain background.
    @MainActor private static func ground(_ rect: MKMapRect, _ look: ImageStyle) async -> Ground {
        let shot = try? await MapShots.shared.shot(rect: rect, canvas: Film.size, pixels: Film.size.width, style: look)
        guard let shot else { return Ground(image: nil, rect: rect) }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true; format.preferredRange = .standard
        let full = Film.full
        let image = UIGraphicsImageRenderer(size: Film.size, format: format).image { c in
            shot.image.draw(in: full)
            look.tint.ui.withAlphaComponent(look.tintStrength).setFill(); c.fill(full, blendMode: .color)
            look.ground.ui.withAlphaComponent(look.wash).setFill(); c.fill(full, blendMode: .normal)
        }
        return Ground(image: image.cgImage, rect: rect)
    }

    // MARK: Heat

    /// Counts how many runs passed over each pixel, and colors it.
    private final class Heat {
        let w: Int, h: Int, scale: Double
        private var count: [UInt32]
        private let mask: CGContext, layer: CGContext
        private var colors: [UInt32] = []

        init(scale: Double) {
            self.scale = scale; w = Int(Film.size.width * scale); h = Int(Film.size.height * scale)
            count = [UInt32](repeating: 0, count: w * h)
            mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            layer = Film.context(w, h)
            mask.translateBy(x: 0, y: CGFloat(h)); mask.scaleBy(x: scale, y: -scale)
            mask.setBlendMode(.lighten); mask.setLineCap(.round); mask.setLineJoin(.round)
        }

        /// `peak` is the count that should glow brightest.
        func color(peak: Double, _ ramp: [RGBA]) {
            let stops = Array(zip([0, 0.25, 0.5, 0.74, 0.92, 1], ramp))
            let k = max(1.4, peak / 3)
            colors = (0...Int(k * 6 * 255)).map { n in
                let t = 1 - exp(-Double(n) / 255 / k), j = max(1, stops.firstIndex { $0.0 >= t } ?? stops.count - 1), a = stops[j - 1], b = stops[j]
                let f = (t - a.0) / (b.0 - a.0), alpha = min(1, t * 4.5)
                func part(_ x: Double, _ y: Double) -> UInt32 { UInt32(min(1, max(0, x + (y - x) * f)) * alpha * 255) }
                return UInt32(alpha * 255) << 24 | part(a.1.r, b.1.r) << 16 | part(a.1.g, b.1.g) << 8 | part(a.1.b, b.1.b)
            }
        }

        func add(_ pieces: [[CGPoint]]) {
            var box = CGRect.null
            for p in pieces { for q in p { box = box.union(CGRect(x: q.x, y: q.y, width: 0, height: 0)) } }
            box = box.insetBy(dx: -18, dy: -18).intersection(CGRect(origin: .zero, size: Film.size))
            if box.isNull || box.isEmpty { return }
            for (width, value) in [(30.0, 0.05), (20, 0.13), (13, 0.34), (7, 1)] {
                mask.setLineWidth(width); mask.setStrokeColor(gray: value, alpha: 1)
                for p in pieces where p.count > 1 { mask.addLines(between: p) }
                mask.strokePath()
            }
            let x0 = max(0, Int(box.minX * scale)), x1 = min(w, Int((box.maxX * scale).rounded(.up))), y0 = max(0, Int(box.minY * scale)), y1 = min(h, Int((box.maxY * scale).rounded(.up)))
            let m = mask.data!.assumingMemoryBound(to: UInt8.self), out = layer.data!.assumingMemoryBound(to: UInt32.self), top = UInt32(max(0, colors.count - 1)), colored = !colors.isEmpty
            count.withUnsafeMutableBufferPointer { count in
                colors.withUnsafeBufferPointer { colors in
                    for y in y0..<y1 {
                        for i in (y * w + x0)..<(y * w + x1) where m[i] > 0 {
                            count[i] += UInt32(m[i]); m[i] = 0
                            if colored { out[i] = colors[Int(min(top, count[i]))] }
                        }
                    }
                }
            }
        }

        /// How many runs share the busiest streets.
        var peak: Double {
            let used = count.filter { $0 >= 200 }.sorted()
            return used.isEmpty ? 1 : Double(used[Int(Double(used.count - 1) * 0.98)]) / 255
        }
        var image: CGImage { layer.makeImage()! }
    }

    // MARK: Film

    /// Plays at normal speed through `show` while it's being saved. Returns the finished video.
    func make(show: @escaping @MainActor (CGImage) -> Void) async throws -> URL {
        let wide = await Self.ground(Self.frame(runs.flatMap(\.pieces), in: CGRect(x: 80, y: 420, width: 920, height: 1180), spare: 0.003), look)
        var close: Ground?
        if let usual { close = await Self.ground(Self.frame(runs[usual.best].pieces, in: CGRect(x: 170, y: 560, width: 740, height: 960), spare: 0), look) }
        try Task.checkCancellation()
        let near = close
        let work = Task.detached(priority: .userInitiated) { try await draw(wide, near, show) }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private func draw(_ wide: Ground, _ close: Ground?, _ show: @escaping @MainActor (CGImage) -> Void) async throws -> URL {
        let lines = runs.map(wide.place), (beats, pile) = HeatMath.schedule(runs.count)
        let trial = Heat(scale: 0.25), heat = Heat(scale: 1)
        for l in lines { trial.add(l) }
        heat.color(peak: trial.peak, theme.ramp)
        try Task.checkCancellation()

        let hold = close == nil ? 3.0 : 1.9, total = Int((pile + hold + (close == nil ? 0 : 4.2)) * Film.fps)
        let formatter = DateFormatter(); formatter.setLocalizedDateFormatFromTemplate(wholeYear ? "MMMM" : "MMMd")
        let dates = runs.map { formatter.string(from: $0.date) }
        var landed = 0, layer: CGImage?
        return try await Film.record("Heat map", frames: total, show: show) { g, t in
            let pieces = beats.firstIndex { $0.start > t } ?? runs.count
            // Runs that have finished drawing join the heat, in order.
            let before = landed
            while landed < runs.count, beats[landed].start + beats[landed].length <= t { heat.add(lines[landed]); landed += 1 }
            if landed != before || layer == nil { layer = heat.image }
            if t < pile + hold || close == nil {
                ground(g, wide); Film.put(g, layer, Film.full)
                for i in landed..<max(landed, pieces) { bright(g, HeatMath.partial(lines[i], Film.ease((t - beats[i].start) / beats[i].length)), head: true) }
                shade(g)
                let shown = max(1, pieces), done = t >= pile
                let number = Film.text(g, "\(shown)", x: 84, y: 300, 240, .heavy, look.ink)
                Film.text(g, shown == 1 ? "run" : "runs", x: 100 + number, y: 300, 90, .heavy, look.ink)
                Film.text(g, done ? place : dates[shown - 1], x: 92, y: 384, 64, .semibold, look.labelColor)
            } else if let close, let usual { finale(g, wide, close, layer, usual, t - pile - hold) }
        }
    }

    /// Moves in on the route you run most and draws it once more.
    private func finale(_ g: CGContext, _ wide: Ground, _ close: Ground, _ layer: CGImage?, _ usual: (best: Int, runs: [Int]), _ t: Double) {
        let c = Film.ease(t / 1.4), k = close.scale / wide.scale, z = pow(k, c)
        // Where the close map sits on the wide one, and the point that stays put while moving in.
        let corner = CGPoint(x: (close.rect.minX - wide.rect.minX) * wide.scale, y: (close.rect.minY - wide.rect.minY) * wide.scale)
        let shift = abs(k - 1) < 0.001 ? c : (z - 1) / (k - 1)
        g.setFillColor(look.ground.ui.cgColor); g.fill(Film.full)
        g.saveGState()
        g.translateBy(x: -corner.x * k * shift, y: -corner.y * k * shift); g.scaleBy(x: z, y: z)
        Film.put(g, wide.image, Film.full)
        // The sharper map fades in on top, exactly in place.
        Film.put(g, close.image, CGRect(x: corner.x, y: corner.y, width: Film.size.width / k, height: Film.size.height / k), Film.ease((t - 0.5) / 0.9))
        g.restoreGState()

        g.saveGState()
        // Apple's logo on the map stays clear.
        g.addRect(Film.full); g.addRect(CGRect(x: 20, y: 1862, width: 116, height: 46)); g.clip(using: .evenOdd)
        g.translateBy(x: -corner.x * k * shift, y: -corner.y * k * shift); g.scaleBy(x: z, y: z)
        Film.put(g, layer, Film.full, 1 - 0.72 * c)
        g.restoreGState()

        if t > 1.4 {
            let route = HeatMath.partial(close.place(runs[usual.best]), Film.ease((t - 1.4) / 1.2))
            for (w, a) in [(46.0, 0.10), (34, 0.16), (24, 0.3)] { Film.stroke(g, route, theme.glow, w, a) }
            Film.stroke(g, route, theme.ramp[4], 14, 1)
        }
        shade(g)
        let each = usual.runs.map { runs[$0].meters }.sorted()[usual.runs.count / 2] / (metric ? 1000 : 1609.344)
        Film.text(g, String(localized: "Your usual"), x: 84, y: 262, 170, .heavy, look.ink, Film.ease((t - 0.5) / 0.4))
        Film.text(g, "\(usual.runs.count) of \(runs.count) runs, about \(String(format: "%.1f", each)) \(metric ? "km" : "miles") each", x: 92, y: 350, 62, .semibold, look.labelColor, Film.ease((t - 0.8) / 0.4))
    }

    // MARK: Drawing

    private func ground(_ g: CGContext, _ m: Ground) {
        if m.image == nil { g.setFillColor(look.ground.ui.cgColor); g.fill(Film.full) } else { Film.put(g, m.image, Film.full) }
    }
    private func bright(_ g: CGContext, _ pieces: [[CGPoint]], head: Bool) {
        // Layered lines instead of a blur, which is too slow to draw for every picture.
        for (w, a) in [(30.0, 0.07), (20, 0.12), (12, 0.25)] { Film.stroke(g, pieces, theme.glow, w, a) }
        Film.stroke(g, pieces, theme.run, 6, 0.95)
        if let p = pieces.last?.last { g.setFillColor(theme.run.ui.cgColor); g.fillEllipse(in: CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22)) }
    }
    private func shade(_ g: CGContext) {
        let c = look.ground.ui
        let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [c.withAlphaComponent(0.95).cgColor, c.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        g.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 0, y: 560), options: [])
    }
}
