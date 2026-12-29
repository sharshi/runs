import Foundation

/// The colors of a film.
struct HeatTheme: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var ground: RGBA
    var ink: RGBA
    var label: RGBA
    /// From a street run once to the one run most.
    var ramp: [RGBA]
    /// The run being drawn, and the light around it.
    var run: RGBA
    var glow: RGBA
    /// The map underneath.
    var dark = true
    var map = MapKind.muted
    var tint: RGBA
    var tintStrength = 0.8
    var wash = 0.42

    /// For the map, and for the app's own controls while this theme is showing.
    var look: ImageStyle {
        var s = ImageStyle(); s.ground = ground; s.ink = ink; s.labelColor = label
        s.map = map; s.mapDark = dark; s.showPlaces = false; s.mapDetail = 2
        s.tint = tint; s.tintStrength = tintStrength; s.wash = wash
        return s
    }

    private static func make(_ name: String, _ ground: Int, ink: Int, label: Int, tint: Int, ramp: [Int], run: Int, glow: Int, dark: Bool = true, tintStrength: Double = 0.8, wash: Double = 0.42) -> HeatTheme {
        HeatTheme(id: name.lowercased(), name: name, ground: RGBA(hex: ground), ink: RGBA(hex: ink), label: RGBA(hex: label), ramp: ramp.map { RGBA(hex: $0) }, run: RGBA(hex: run), glow: RGBA(hex: glow),
                  dark: dark, tint: RGBA(hex: tint), tintStrength: tintStrength, wash: wash)
    }

    static let ready: [HeatTheme] = [
        make("Ember", 0x0E0B1E, ink: 0xFFFFFF, label: 0xCFC4E6, tint: 0x2B1F5C, ramp: [0x3A1C8C, 0x8A2BD6, 0xF0387A, 0xFF8A2A, 0xFFE27A, 0xFFFFF0], run: 0xFFFFFF, glow: 0xFFB36B),
        make("Dusk", 0x141A33, ink: 0xFFFFFF, label: 0xB9C2E4, tint: 0x232C5C, ramp: [0x8C4A52, 0xFF8A66, 0xFF6FA3, 0xB58CFF, 0x6FC3FF, 0xE4F4FF], run: 0xFFFFFF, glow: 0xB58CFF),
        make("Ice", 0x06141F, ink: 0xFFFFFF, label: 0xB4D3E3, tint: 0x0E3A5C, ramp: [0x12407F, 0x1769C4, 0x1FA2E8, 0x5FD6F5, 0xBDF3FF, 0xFFFFFF], run: 0xFFFFFF, glow: 0x7FDCFF),
        make("Aurora", 0x071A17, ink: 0xFFFFFF, label: 0xB5D9CC, tint: 0x0D4A40, ramp: [0x14566B, 0x118C7E, 0x2CC77B, 0x9BE65A, 0xEAF98A, 0xFFFFF0], run: 0xFFFFFF, glow: 0x8DF5B0),
        make("Night", 0x000000, ink: 0xFFFFFF, label: 0xBDBDBD, tint: 0x000000, ramp: [0x4A4A4A, 0x767676, 0xA3A3A3, 0xCFCFCF, 0xEFEFEF, 0xFFFFFF], run: 0xFFFFFF, glow: 0xFFFFFF, tintStrength: 1),
        make("Paper", 0xF6F6F2, ink: 0x16181C, label: 0x4C515A, tint: 0xD9DCD6, ramp: [0xF3B8A6, 0xEE8B74, 0xE2543F, 0xBF2A35, 0x86173A, 0x4A0D33], run: 0x16181C, glow: 0xE2543F, dark: false, tintStrength: 0.9, wash: 0.5),
        make("Sky", 0xE6F0FB, ink: 0x0B1F3F, label: 0x3A5378, tint: 0xBBD4F0, ramp: [0xA5C4EE, 0x739FE6, 0x4573DA, 0x4A43C4, 0x5A1FA0, 0x3A0B6B], run: 0x0B1F3F, glow: 0x4573DA, dark: false, tintStrength: 0.7, wash: 0.5)
    ]

    /// Built from the look you're using on your cards.
    static func mine(_ s: ImageStyle) -> HeatTheme {
        let ink = s.onGround
        func mix(_ a: RGBA, _ b: RGBA, _ t: Double) -> RGBA { RGBA(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t) }
        // A route color too close to the background couldn't be seen.
        let route = s.routeColor.contrast(s.ground) >= 2 ? s.routeColor : mix(s.routeColor, ink, 0.5)
        return HeatTheme(id: "mine", name: "My look", ground: s.ground, ink: ink, label: mix(ink, s.ground, 0.25),
                         ramp: [mix(route, s.ground, 0.62), mix(route, s.ground, 0.38), mix(route, s.ground, 0.15), route, mix(route, ink, 0.45), mix(route, ink, 0.85)],
                         run: ink, glow: route, dark: s.mapDark, map: s.map == .none || s.map == .hybrid ? .muted : s.map,
                         tint: s.tint, tintStrength: max(0.5, s.tintStrength), wash: max(0.42, s.wash))
    }

    static func all(_ look: ImageStyle) -> [HeatTheme] { ready + [mine(look)] }
    static func named(_ id: String, _ look: ImageStyle) -> HeatTheme { all(look).first { $0.id == id } ?? ready[0] }
}
