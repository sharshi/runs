import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct RGBA: Codable, Hashable {
    var r, g, b: Double
    var a = 1.0
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init(hex: Int) { self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }
    init(hue h: Double, saturation s: Double, brightness v: Double) {
        func f(_ n: Double) -> Double { let k = (n + h.truncatingRemainder(dividingBy: 1) * 6).truncatingRemainder(dividingBy: 6); return v - v * s * max(0, min(k, 4 - k, 1)) }
        self.init(f(5), f(3), f(1))
    }
    var luminance: Double {
        func l(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * l(r) + 0.7152 * l(g) + 0.0722 * l(b)
    }
    func contrast(_ o: RGBA) -> Double { let a = luminance, b = o.luminance; return (max(a, b) + 0.05) / (min(a, b) + 0.05) }
}

enum ImageFormat: String, Codable, CaseIterable, Identifiable {
    case story, post, square
    var id: String { rawValue }
    var name: String { switch self { case .story: "Story 9:16"; case .post: "Post 4:5"; case .square: "Square" } }
    var size: CGSize { switch self { case .story: CGSize(width: 1080, height: 1920); case .post: CGSize(width: 1080, height: 1350); case .square: CGSize(width: 1080, height: 1080) } }
    var typeScale: Double { self == .square ? 0.78 : 1 }
}
enum MapKind: String, Codable, CaseIterable, Identifiable { case standard, muted, satellite, hybrid, none; var id: String { rawValue }
    var name: String { switch self { case .standard: "Standard"; case .muted: "Muted"; case .satellite: "Satellite"; case .hybrid: "Satellite with labels"; case .none: "No map" } } }
enum TintMode: String, Codable, CaseIterable, Identifiable { case color, multiply, screen; var id: String { rawValue }
    var name: String { switch self { case .color: "Recolor"; case .multiply: "Darken"; case .screen: "Lighten" } } }
enum BorderEdge: String, Codable, CaseIterable, Identifiable { case fade, cut; var id: String { rawValue }
    var name: String { self == .fade ? "Fade" : "Clean break" } }

enum TextBacking: String, Codable, CaseIterable, Identifiable { case outline, glass = "pane", fade, none; var id: String { rawValue }
    var name: String { switch self { case .outline: "Outline"; case .glass: "Glass"; case .fade: "Fade"; case .none: "Nothing" } } }

/// Every visual choice in one value. Saved looks are just this, encoded.
struct ImageStyle: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = "Untitled"
    var format = ImageFormat.post
    /// In reading order. The first one is the big lead number.
    var stats: [StatKind] = [.distance, .time, .pace, .climb]

    // Colors
    var ground = RGBA(hex: 0xF6F4F1)
    var ink = RGBA(hex: 0x1D1A19)
    var labelColor = RGBA(hex: 0x6A605C)
    /// Draws numbers and labels in the route's color instead of their own.
    var matchText = false

    // Map
    var map = MapKind.muted
    var mapDark = false
    var saturation = 0.4
    var tint = RGBA(hex: 0xF6F4F1)
    var tintMode = TintMode.color
    var tintStrength = 0.0
    /// How much the background color washes over the whole map.
    var wash = 0.15
    var showPlaces = false
    /// Bigger makes street names and lines larger on the image.
    var mapDetail = 3.0

    // Text
    /// "system", "rounded", "serif", "mono", or any font family installed on the phone.
    var font = "system"
    var condensed = true
    var weight = 0.7
    var leadSize = 210.0
    var statSize = 104.0
    var labelSize = 34.0
    var showLabels = true
    var capsLabels = false
    /// What sits between the map and each number.
    var backing = TextBacking.outline
    /// How strongly the background color shows there.
    var textFade = 0.85

    // Route
    var routeColor = RGBA(hex: 0xD8371B)
    var routeEnd = RGBA(hex: 0xD8371B)
    var routeGradient = false
    var routeWidth = 13.0
    var outlineWidth = 8.0
    var glow = 0.0
    var markers = false
    /// What to draw when a run has no route.
    var indoor = IndoorShape.heart

    // Border
    var border = true
    var borderColor = RGBA(hex: 0x1D1A19)
    var borderWidth = 5.0
    var borderInset = 50.0
    var cornerRadius = 30.0
    var edge = BorderEdge.fade
    var borderGap = 40.0
    var fadeLength = 100.0

    // Layout
    var padding = 62.0
    var clearance = 44.0
    var spread = 1.0
    var metric = false

    var numberInk: RGBA { matchText ? routeColor : ink }
    var labelInk: RGBA { matchText ? routeColor : labelColor }

    /// Black or white, whichever reads better on the background. The app's own controls use it, so they stay
    /// readable even if the chosen text color doesn't.
    var onGround: RGBA {
        let white = RGBA(hex: 0xFFFFFF), black = RGBA(hex: 0x000000)
        return ground.contrast(white) >= ground.contrast(black) ? white : black
    }

    /// True when going from `other` to this only recolors the picture, so it can be redrawn without a new layout or map.
    func onlyRecolors(_ other: ImageStyle) -> Bool {
        var a = self
        a.id = other.id; a.name = other.name
        a.ground = other.ground; a.ink = other.ink; a.labelColor = other.labelColor; a.matchText = other.matchText
        a.saturation = other.saturation; a.tint = other.tint; a.tintMode = other.tintMode; a.tintStrength = other.tintStrength; a.wash = other.wash
        a.textFade = other.textFade; a.backing = other.backing
        a.routeColor = other.routeColor; a.routeEnd = other.routeEnd; a.routeGradient = other.routeGradient
        a.routeWidth = other.routeWidth; a.outlineWidth = other.outlineWidth; a.glow = other.glow; a.markers = other.markers
        a.borderColor = other.borderColor; a.borderWidth = other.borderWidth; a.edge = other.edge; a.fadeLength = other.fadeLength
        return a == other
    }

    var layoutOptions: LayoutOptions {
        // The logo is always the same size in points, and one point is `mapDetail` image units.
        let d = min(4, max(2, mapDetail.rounded())), logo = CGRect(x: 13 * d, y: format.size.height - 27 * d, width: 53 * d, height: 18 * d)
        return LayoutOptions(canvas: format.size, borderInset: border ? borderInset : 20, cornerRadius: cornerRadius, padding: padding,
                      routeMargin: 30, clearance: clearance, borderGap: borderGap, hasBorder: border, spread: spread, logo: map == .none ? nil : logo)
    }
}

extension ImageStyle {
    /// Reads a saved look, filling in defaults for any option added since it was saved.
    static func decode(_ data: Data) -> ImageStyle? {
        guard let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(ImageStyle())) as? [String: Any],
              var saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Glass was once what every look had without choosing it, saved as "glass". Those get the outline.
        if saved["backing"] as? String == "glass" { saved["backing"] = nil }
        guard let merged = try? JSONSerialization.data(withJSONObject: base.merging(saved) { _, new in new }) else { return nil }
        return try? JSONDecoder().decode(ImageStyle.self, from: merged)
    }

    static let starters: [ImageStyle] = {
        func make(_ name: String, _ edit: (inout ImageStyle) -> Void) -> ImageStyle { var s = ImageStyle(); s.name = name; edit(&s); return s }
        return [
            make("Daylight") { _ in },
            make("Track") {
                $0.ground = RGBA(hex: 0xB23A24); $0.ink = RGBA(hex: 0xFFFFFF); $0.labelColor = RGBA(hex: 0xFFD9CE); $0.borderColor = $0.ink; $0.routeColor = $0.ink
                $0.mapDark = true; $0.saturation = 0; $0.tint = $0.ground; $0.tintMode = .screen; $0.tintStrength = 0.9; $0.wash = 0.35
            },
            make("Night") {
                $0.ground = RGBA(hex: 0x111111); $0.ink = RGBA(hex: 0xFFFFFF); $0.labelColor = RGBA(hex: 0xB5B5B5); $0.borderColor = $0.ink; $0.routeColor = $0.ink
                $0.mapDark = true; $0.saturation = 0
            },
            make("Dusk") {
                $0.ground = RGBA(hex: 0x2A1838); $0.ink = RGBA(hex: 0xFFF3EE); $0.labelColor = RGBA(hex: 0xC8B0D0); $0.borderColor = $0.ink
                $0.routeColor = RGBA(hex: 0xFF9A86); $0.routeEnd = RGBA(hex: 0xFFD27A); $0.routeGradient = true; $0.glow = 0.5
                $0.mapDark = true; $0.saturation = 0.2; $0.tint = RGBA(hex: 0x6B3F8C); $0.tintStrength = 0.7; $0.wash = 0.25; $0.font = "rounded"; $0.condensed = false; $0.leadSize = 180; $0.statSize = 86
            },
            make("From above") {
                $0.map = .satellite; $0.saturation = 0.75; $0.wash = 0.1; $0.ground = RGBA(hex: 0x0E1A14); $0.ink = RGBA(hex: 0xFFFFFF); $0.labelColor = RGBA(hex: 0xDCE6DF)
                $0.borderColor = $0.ink; $0.borderWidth = 3; $0.routeColor = RGBA(hex: 0xFFE14D); $0.textFade = 0.6; $0.edge = .cut
            },
            make("Bookplate") {
                $0.font = "serif"; $0.condensed = false; $0.weight = 0.4; $0.leadSize = 170; $0.statSize = 80; $0.labelSize = 30
                $0.ground = RGBA(hex: 0xFFFFFF); $0.ink = RGBA(hex: 0x14233B); $0.labelColor = RGBA(hex: 0x55627A); $0.borderColor = $0.ink; $0.borderWidth = 2; $0.cornerRadius = 0
                $0.routeColor = RGBA(hex: 0x1F4E9E); $0.routeWidth = 9; $0.saturation = 0; $0.wash = 0.35; $0.edge = .cut
            },
            make("Just the line") {
                $0.map = .none; $0.ground = RGBA(hex: 0x1652F0); $0.ink = RGBA(hex: 0xFFFFFF); $0.labelColor = RGBA(hex: 0xCFDCFF); $0.borderColor = $0.ink
                $0.routeColor = $0.ink; $0.routeWidth = 20; $0.outlineWidth = 0; $0.weight = 0.9
            }
        ]
    }()

    /// A new color, type and line combination that stays readable. Size, stats and layout are left alone.
    func shuffled() -> ImageStyle { var g = SystemRandomNumberGenerator(); return shuffled(using: &g) }

    func shuffled<G: RandomNumberGenerator>(using g: inout G) -> ImageStyle {
        var s = self
        let a = g.next(), b = g.next()
        func byte(_ x: UInt64, _ i: UInt64) -> UInt8 { UInt8(truncatingIfNeeded: x >> (i * 8)) }
        s.id = UUID(uuid: (byte(a, 0), byte(a, 1), byte(a, 2), byte(a, 3), byte(a, 4), byte(a, 5), byte(a, 6), byte(a, 7),
                           byte(b, 0), byte(b, 1), byte(b, 2), byte(b, 3), byte(b, 4), byte(b, 5), byte(b, 6), byte(b, 7)))
        s.name = "Shuffle"
        s.matchText = Bool.random(using: &g)
        // Small labels need more contrast than a thick line does.
        let needed = s.matchText ? 4.5 : 3.0
        let hue = Double.random(in: 0..<1, using: &g), dark = Bool.random(using: &g)
        s.ground = dark ? RGBA(hue: hue, saturation: .random(in: 0.3...0.85, using: &g), brightness: .random(in: 0.1...0.38, using: &g)) : RGBA(hue: hue, saturation: .random(in: 0...0.14, using: &g), brightness: .random(in: 0.95...1, using: &g))
        s.ink = dark ? RGBA(hue: hue, saturation: 0.04, brightness: 1) : RGBA(hue: hue, saturation: 0.6, brightness: 0.16)
        s.labelColor = dark ? RGBA(hue: hue, saturation: 0.15, brightness: 0.86) : RGBA(hue: hue, saturation: 0.3, brightness: 0.4)
        s.borderColor = s.ink
        for _ in 0..<40 {
            s.routeColor = RGBA(hue: hue + .random(in: 0.25...0.75, using: &g), saturation: .random(in: 0.35...0.95, using: &g), brightness: dark ? 1 : .random(in: 0.45...0.9, using: &g))
            if s.routeColor.contrast(s.ground) >= needed { break }
        }
        if s.routeColor.contrast(s.ground) < needed { s.routeColor = s.ink }
        s.routeEnd = RGBA(hue: hue + .random(in: 0.25...0.75, using: &g), saturation: 0.7, brightness: dark ? 1 : 0.7)
        if s.routeEnd.contrast(s.ground) < 3 { s.routeEnd = s.routeColor }
        s.indoor = Bool.random(using: &g) ? .heart : .track
        s.routeGradient = Int.random(in: 0..<3, using: &g) == 0
        s.map = [.muted, .muted, .standard].randomElement(using: &g)!
        s.mapDark = dark; s.saturation = .random(in: 0...0.5, using: &g); s.tint = s.ground; s.tintMode = .color
        s.tintStrength = .random(in: 0...0.8, using: &g); s.wash = .random(in: 0.1...0.4, using: &g)
        let f = [("system", true), ("system", false), ("rounded", false), ("serif", false), ("mono", false)].randomElement(using: &g)!
        s.font = f.0; s.condensed = f.1; s.weight = [0.4, 0.6, 0.7, 0.9].randomElement(using: &g)!
        s.leadSize = f.1 ? 210 : 170; s.statSize = f.1 ? 104 : 80
        s.routeWidth = .random(in: 8...20, using: &g); s.glow = dark && Bool.random(using: &g) ? 0.6 : 0
        s.borderWidth = [2, 4, 6, 9].randomElement(using: &g)!; s.cornerRadius = [0, 14, 30, 60].randomElement(using: &g)!; s.edge = Bool.random(using: &g) ? .fade : .cut
        return s
    }
}

/// Gives the same "random" results every time for the same seed, so a card doesn't change while you scroll.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
