import MapKit
import UIKit

extension RGBA {
    var ui: UIColor { UIColor(red: r, green: g, blue: b, alpha: a) }
    func faded(_ alpha: Double) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: alpha) }
}

/// Draws the finished picture: map, fades, border, route, numbers.
enum ShareImage {
    enum Problem: LocalizedError {
        case noRoom, map(String)
        var errorDescription: String? {
            switch self {
            case .noRoom: "These stats don't fit around this route. Remove one, or choose a taller size."
            case .map(let why): "Apple Maps didn't load: \(why)"
            }
        }
    }

    private struct Cell { var value: NSAttributedString; var unit: NSAttributedString?; var label: NSAttributedString?; var cap, ascent, unitAscent, unitX, labelY: CGFloat; var size: CGSize
        /// The same letters as an outline, `width` thick on both sides together.
        func stroked(_ color: UIColor, _ width: CGFloat) -> Cell {
            func line(_ t: NSAttributedString) -> NSAttributedString {
                let new = NSMutableAttributedString(attributedString: t), size = (t.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 1
                // Small text gets a thinner line. The attribute is a percentage of the type size.
                new.addAttributes([.strokeColor: color, .strokeWidth: min(width, 4 + size * 0.07) * 2 / size * 100], range: NSRange(location: 0, length: t.length))
                return new
            }
            var c = self; c.value = line(value); c.unit = unit.map(line); c.label = label.map(line); return c
        }
    }

    /// `width` is the output width in pixels: 1080 to share, smaller for thumbnails.
    /// A `sketch` is for while a slider moves: it stretches a map that's already loaded instead of asking for the exact one.
    static func make(run: RunDetail, style chosen: ImageStyle, hidden: Hidden, width: CGFloat = 1080, sketch: Bool = false) async throws -> UIImage {
        let parts = hidden.visible(run.points, seed: run.seed, trims: !run.isSample)
        let coords = parts.map { smooth($0) }
        var style = chosen
        // Treadmill runs have no route, so draw the run's own data in its place, without a map.
        let art = coords.isEmpty ? IndoorArt.make(style.indoor, numbers: run.numbers, heart: run.heart, format: style.format, metric: style.metric) : nil
        if art != nil { style.map = .none }
        let origin = (coords.first?.first).map { MKMapPoint($0) } ?? MKMapPoint(x: 0, y: 0)
        let route = art?.lines ?? coords.map { $0.map { c -> CGPoint in let p = MKMapPoint(c); return CGPoint(x: p.x - origin.x, y: p.y - origin.y) } }

        // Same type size every time, stepping down only if the numbers can't fit clear of the route.
        let kinds = style.stats.filter { run.numbers.text($0, metric: style.metric) != nil }
        var found: (ImageLayout, [String: Cell])?
        for shrink in [1, 0.88, 0.76, 0.64, 0.52] {
            var cells: [String: Cell] = [:]
            for (i, k) in kinds.enumerated() { cells[k.rawValue] = cell(k, run.numbers, style, lead: i == 0, scale: style.format.typeScale * shrink) }
            let boxes = kinds.compactMap { k in cells[k.rawValue].map { StatBox(id: k.rawValue, size: $0.size) } }
            if let l = LayoutEngine.solve(route: route + (art?.guide ?? []), lead: boxes.first, rest: Array(boxes.dropFirst()), options: style.layoutOptions) { found = (l, cells); break }
        }
        guard let (layout, cells) = found else { throw Problem.noRoom }
        try Task.checkCancellation()

        let canvas = style.format.size
        let s = layout.scale
        if let gap = art?.gap { style.routeWidth = min(style.routeWidth, gap * s * 0.6); style.outlineWidth = 0 }
        let rect = MKMapRect(x: origin.x - layout.offset.x / s, y: origin.y - layout.offset.y / s, width: canvas.width / s, height: canvas.height / s)
        let old = sketch && style.map != .none ? await MapShots.shared.nearest(rect, style) : nil
        if sketch && style.map != .none && old == nil { throw Problem.noRoom }
        let shot = style.map == .none || sketch ? nil : try await MapShots.shared.shot(rect: rect, canvas: canvas, pixels: width, style: style)
        try Task.checkCancellation()

        // Take line positions from the map itself, so the route always sits on the streets.
        let line: [[CGPoint]] = route.enumerated().map { i, seg in
            seg.enumerated().map { j, flat in
                guard let shot else { return layout.place(flat) }
                let p = shot.point(for: coords[i][j]), f = canvas.width / shot.image.size.width
                return CGPoint(x: p.x * f, y: p.y * f)
            }
        }

        let k = width / canvas.width
        let look = style
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: (canvas.height * k).rounded()), format: format).image { r in
            let g = r.cgContext
            g.scaleBy(x: k, y: k)
            let full = CGRect(origin: .zero, size: canvas)
            look.ground.ui.setFill(); g.fill(full)
            if let image = shot?.image ?? old?.shot.image {
                let f = canvas.width / rect.width
                drawMap(g, image, full, at: old.map { CGRect(x: ($0.rect.minX - rect.minX) * f, y: ($0.rect.minY - rect.minY) * f, width: $0.rect.width * f, height: $0.rect.height * f) } ?? full, look)
                let rects = layout.stats.map(\.rect)
                switch look.backing {
                case .outline: outline(g, layout.stats.compactMap { p in cells[p.id].map { ($0, p.rect.origin) } }, look, k)
                case .glass: if let map = r.currentImage.cgImage { Glass.draw(g, under: map, rects, look, k: k) }
                case .fade: for rect in rects { fade(g, rect, look) }
                case .none: break
                }
            }
            if let art { drawIndoorBackdrop(g, art, layout, line, full, look) }
            if look.border { drawBorder(g, layout.border, look) }
            drawRoute(g, line, look, k, ends: look.markers && !hidden.ends && art == nil)
            for p in layout.stats { if let c = cells[p.id] { draw(c, at: p.rect.origin) } }
        }
    }

    // MARK: Pieces

    /// A soft light behind the line, so the picture has depth without a map.
    private static func drawIndoorBackdrop(_ g: CGContext, _ art: IndoorArt, _ layout: ImageLayout, _ line: [[CGPoint]], _ full: CGRect, _ s: ImageStyle) {
        let all = line.flatMap { $0 }
        if let left = all.map(\.x).min(), let right = all.map(\.x).max(), let top = all.map(\.y).min(), let bottom = all.map(\.y).max(),
           let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [s.routeColor.faded(0.2).cgColor, s.routeColor.faded(0).cgColor] as CFArray, locations: [0, 1]) {
            let center = CGPoint(x: (left + right) / 2, y: (top + bottom) / 2)
            g.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: full.width * 0.75, options: [])
        }
        g.setLineCap(.round); g.setLineJoin(.round); g.setLineWidth(s.routeWidth); g.setStrokeColor(s.routeColor.faded(0.25).cgColor)
        for part in art.guide where part.count > 1 { g.addLines(between: part.map(layout.place)); g.strokePath() }
    }

    private static func drawMap(_ g: CGContext, _ image: UIImage, _ full: CGRect, at place: CGRect, _ s: ImageStyle) {
        image.draw(in: place)
        if s.saturation < 1 { g.setBlendMode(.saturation); UIColor(white: 0.5, alpha: 1 - s.saturation).setFill(); g.fill(full) }
        if s.tintStrength > 0 {
            g.setBlendMode(s.tintMode == .color ? .color : s.tintMode == .multiply ? .multiply : .screen)
            s.tint.faded(s.tintStrength).setFill(); g.fill(full)
        }
        g.setBlendMode(.normal)
        if s.wash > 0 { s.ground.faded(s.wash).setFill(); g.fill(full) }
    }

    /// The background color hugs the letters, like street names on a map and like the line around the route. No box.
    private static func outline(_ g: CGContext, _ stats: [(Cell, CGPoint)], _ s: ImageStyle, _ k: CGFloat) {
        guard s.textFade > 0 else { return }
        g.saveGState(); defer { g.restoreGState() }
        g.setLineJoin(.round); g.setLineCap(.round)
        // A soft glow first, so the map quiets down gradually, then a thin edge. Shadows ignore the scale, hence `k`.
        for (blur, line, alpha) in [(26.0, 14.0, 0.55), (0, 9.0, 1)] {
            g.setAlpha(alpha * s.textFade)
            g.setShadow(offset: .zero, blur: blur * k, color: blur > 0 ? s.ground.ui.cgColor : nil)
            g.beginTransparencyLayer(auxiliaryInfo: nil)
            for (c, p) in stats { draw(c.stroked(s.ground.ui, line), at: p) }
            g.endTransparencyLayer()
        }
    }

    /// The map dissolves behind each number instead of sitting in a box.
    private static func fade(_ g: CGContext, _ r: CGRect, _ s: ImageStyle) {
        guard s.textFade > 0 else { return }
        let layers = 20
        s.ground.faded(1 - pow(1 - min(s.textFade, 0.995), 1.5 / Double(layers))).setFill()
        for i in 0..<layers {
            let out = 14 + 66 * CGFloat(i) / CGFloat(layers)
            g.addPath(UIBezierPath(roundedRect: r.insetBy(dx: -out, dy: -out), cornerRadius: out).cgPath); g.fillPath()
        }
    }

    private static func drawBorder(_ g: CGContext, _ b: BorderPath, _ s: ImageStyle) {
        g.setLineWidth(s.borderWidth); g.setLineJoin(.round)
        guard let pieces = b.pieces else {
            g.setStrokeColor(s.borderColor.ui.cgColor); g.addLines(between: b.outline); g.closePath(); g.strokePath()
            return
        }
        for p in pieces {
            // Points are 3 px apart.
            let m = s.edge == .fade ? min(Int(s.fadeLength / 3), p.count / 2 - 1) : 0
            g.setLineCap(m > 0 ? .butt : .round)
            g.setStrokeColor(s.borderColor.ui.cgColor)
            g.addLines(between: Array(p[m..<(p.count - m)])); g.strokePath()
            for j in 0..<m {
                g.setStrokeColor(s.borderColor.faded(s.borderColor.a * Double(j + 1) / Double(m + 1)).cgColor)
                g.move(to: p[j]); g.addLine(to: p[j + 1])
                g.move(to: p[p.count - 1 - j]); g.addLine(to: p[p.count - 2 - j])
                g.strokePath()
            }
        }
    }

    private static func drawRoute(_ g: CGContext, _ line: [[CGPoint]], _ s: ImageStyle, _ k: CGFloat, ends: Bool) {
        let path = CGMutablePath()
        for seg in line where seg.count > 1 { path.addLines(between: seg) }
        g.setLineCap(.round); g.setLineJoin(.round)
        if s.outlineWidth > 0 { g.addPath(path); g.setStrokeColor(s.ground.ui.cgColor); g.setLineWidth(s.routeWidth + 2 * s.outlineWidth); g.strokePath() }
        g.saveGState()
        // Shadow blur is measured in output pixels, so it has to follow the output size.
        if s.glow > 0 { g.setShadow(offset: .zero, blur: 60 * s.glow * k, color: s.routeColor.ui.cgColor) }
        g.addPath(path); g.setStrokeColor(s.routeColor.ui.cgColor); g.setLineWidth(s.routeWidth); g.strokePath()
        g.restoreGState()
        if s.routeGradient, let a = line.first?.first, let z = line.last?.last,
           let shade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [s.routeColor.ui.cgColor, s.routeEnd.ui.cgColor] as CFArray, locations: [0, 1]) {
            let box = path.boundingBoxOfPath
            // Loops end where they start, so shade those corner to corner instead.
            let loop = hypot(a.x - z.x, a.y - z.y) < 0.3 * max(box.width, box.height)
            g.saveGState()
            g.addPath(path); g.setLineWidth(s.routeWidth); g.replacePathWithStrokedPath(); g.clip()
            g.drawLinearGradient(shade, start: loop ? CGPoint(x: box.minX, y: box.minY) : a, end: loop ? CGPoint(x: box.maxX, y: box.maxY) : z, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            g.restoreGState()
        }
        guard ends, let a = line.first?.first, let z = line.last?.last else { return }
        let r = s.routeWidth * 1.3
        for (p, fill, ring) in [(a, s.ground, s.routeColor), (z, s.routeGradient ? s.routeEnd : s.routeColor, s.ground)] {
            let box = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
            g.setFillColor(fill.ui.cgColor); g.fillEllipse(in: box)
            g.setStrokeColor(ring.ui.cgColor); g.setLineWidth(s.routeWidth * 0.6); g.strokeEllipse(in: box)
        }
    }

    // MARK: Text

    private static func cell(_ kind: StatKind, _ n: RunNumbers, _ s: ImageStyle, lead: Bool, scale: Double) -> Cell? {
        guard let (v, u) = n.text(kind, metric: s.metric) else { return nil }
        let size = (lead ? s.leadSize : s.statSize) * scale
        let big = font(s, size), small = font(s, size * 0.42), tag = font(s, s.labelSize * max(0.88, scale) * (lead ? 1.12 : 1), weight: 0.5, condensed: false)
        let value = NSAttributedString(string: v, attributes: [.font: big, .foregroundColor: s.numberInk.ui])
        let unit = u.isEmpty ? nil : NSAttributedString(string: u, attributes: [.font: small, .foregroundColor: s.numberInk.ui])
        let text = s.capsLabels ? kind.label.uppercased() : kind.label
        let label = s.showLabels ? NSAttributedString(string: text, attributes: [.font: tag, .foregroundColor: s.labelInk.ui, .kern: s.capsLabels ? tag.pointSize * 0.06 : 0]) : nil
        let unitX = value.size().width + size * 0.08
        let width = max(unit.map { unitX + $0.size().width } ?? value.size().width, label?.size().width ?? 0)
        let labelY = big.capHeight + tag.pointSize * 0.4
        return Cell(value: value, unit: unit, label: label, cap: big.capHeight, ascent: big.ascender, unitAscent: small.ascender, unitX: unitX, labelY: labelY,
                    size: CGSize(width: width, height: label == nil ? big.capHeight : labelY + tag.pointSize))
    }

    private static func draw(_ c: Cell, at p: CGPoint) {
        let base = p.y + c.cap
        c.value.draw(at: CGPoint(x: p.x, y: base - c.ascent))
        c.unit?.draw(at: CGPoint(x: p.x + c.unitX, y: base - c.unitAscent))
        c.label?.draw(at: CGPoint(x: p.x, y: p.y + c.labelY))
    }

    static func font(_ s: ImageStyle, _ size: Double, weight: Double? = nil, condensed: Bool? = nil) -> UIFont {
        let w: UIFont.Weight
        switch weight ?? s.weight {
        case ..<0.35: w = .light
        case ..<0.45: w = .regular
        case ..<0.55: w = .medium
        case ..<0.65: w = .semibold
        case ..<0.75: w = .bold
        case ..<0.85: w = .heavy
        default: w = .black
        }
        let designs: [String: UIFontDescriptor.SystemDesign] = ["system": .default, "rounded": .rounded, "serif": .serif, "mono": .monospaced]
        guard let design = designs[s.font] else {
            return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: s.font, .traits: [UIFontDescriptor.TraitKey.weight: w]]), size: size)
        }
        if design == .default { return .systemFont(ofSize: size, weight: w, width: (condensed ?? s.condensed) ? .condensed : .standard) }
        let base = UIFont.systemFont(ofSize: size, weight: w)
        return base.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: size) } ?? base
    }

    /// Light smoothing so GPS wobble doesn't show at large sizes. The ends stay put.
    private static func smooth(_ p: [TrackPoint]) -> [CLLocationCoordinate2D] {
        p.indices.map { i in
            let reach = min(2, i, p.count - 1 - i), w = p[(i - reach)...(i + reach)], n = Double(w.count)
            return CLLocationCoordinate2D(latitude: w.reduce(0) { $0 + $1.lat } / n, longitude: w.reduce(0) { $0 + $1.lon } / n)
        }
    }
}

/// Fetches Apple Maps pictures and keeps recent ones, so changing a color doesn't reload the map.
@MainActor final class MapShots {
    static let shared = MapShots()
    private var recent: [(key: String, shot: MKMapSnapshotter.Snapshot, rect: MKMapRect, dark: Bool, kind: MapKind)] = []

    /// The loaded map that covers the most of `rect`, preferring the same kind and the sharpest.
    func nearest(_ rect: MKMapRect, _ style: ImageStyle) -> (shot: MKMapSnapshotter.Snapshot, rect: MKMapRect)? {
        func worth(_ i: Int) -> Double {
            let r = recent[i], both = r.rect.intersection(rect)
            guard !both.isNull, both.width * both.height > 0.3 * rect.width * rect.height else { return 0 }
            let same = r.kind == style.map && r.dark == style.mapDark, pixels = r.shot.image.size.width * r.shot.image.scale
            return (same ? 10 : 0) + (pixels > 1000 ? 5 : 0) + both.width * both.height / (rect.width * rect.height) + Double(i) * 1e-4 + 1
        }
        guard let best = recent.indices.max(by: { worth($0) < worth($1) }), worth(best) > 0 else { return nil }
        return (recent[best].shot, recent[best].rect)
    }

    func shot(rect: MKMapRect, canvas: CGSize, pixels: CGFloat, style: ImageStyle) async throws -> MKMapSnapshotter.Snapshot {
        let detail = CGFloat(min(4, max(2, style.mapDetail.rounded())))
        let key = "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height)),\(Int(pixels)),\(style.map.rawValue),\(style.mapDark),\(style.showPlaces),\(detail)"
        if let hit = recent.first(where: { $0.key == key }) { return hit.shot }

        let o = MKMapSnapshotter.Options()
        o.mapRect = rect
        o.size = CGSize(width: canvas.width / detail, height: canvas.height / detail)
        // Apple Maps fails above 3x, so the largest street size comes out a little softer.
        let scale = min(3, max(1, pixels / o.size.width)), dark = style.mapDark
        o.traitCollection = UITraitCollection { $0.displayScale = scale; $0.userInterfaceStyle = dark ? .dark : .light }
        let places: MKPointOfInterestFilter = style.showPlaces ? .includingAll : .excludingAll
        switch style.map {
        case .satellite:
            o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
        case .hybrid:
            let c = MKHybridMapConfiguration(elevationStyle: .flat); c.pointOfInterestFilter = places
            o.preferredConfiguration = c
        case .standard, .muted, .none:
            let c = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: style.map == .muted ? .muted : .default); c.pointOfInterestFilter = places
            o.preferredConfiguration = c
        }
        do {
            let shot = try await MKMapSnapshotter(options: o).start()
            recent.append((key, shot, rect, dark, style.map))
            if recent.count > 40 { recent.removeFirst() }
            return shot
        } catch is CancellationError { throw CancellationError() } catch { throw ShareImage.Problem.map(error.localizedDescription) }
    }
}
