import Foundation

/// The parts for building your own Treadmile sensor. Nothing is sold by this app; these are links to other stores.
struct BuildPart: Identifiable {
    var name, note, page: String
    var id: String { name }
}

enum BuildGuide {
    static let parts = [
        BuildPart(name: "M5Stack ATOM Lite", note: "The small computer that counts and talks over Bluetooth.",
                  page: "https://shop.m5stack.com/products/atom-lite-esp32-development-kit"),
        BuildPart(name: "KY-003 Hall sensor (A3144E)", note: "Senses the magnet going past. Sold in a pack of six.",
                  page: "https://www.amazon.com/dp/B0F32JZWM7"),
        BuildPart(name: "Male-to-female jumper wires, 20 cm", note: "You need three.",
                  page: "https://www.amazon.com/dp/B0BRTHR2RL"),
        BuildPart(name: "Small neodymium disc magnet, about 8 × 3 mm", note: "Skip it if your front roller already has one.",
                  page: "https://www.amazon.com/s?k=8mm+x+3mm+neodymium+disc+magnet")
    ]

    static let safety = [
        "Unplug the treadmill and take out the safety key before you open a cover or mount anything. There's mains voltage under the motor hood.",
        "Keep the wires, the sensor and the board away from the moving belt, roller, drive belt and motor.",
        "You build and use this at your own risk.",
        "Changing your treadmill may affect its warranty."
    ]

    /// Affiliate tags by store, added to that store's links. Empty, so the links are plain. For example:
    /// `"www.amazon.com": URLQueryItem(name: "tag", value: "name-20")`. If you add one, the guide has to say so.
    static let affiliateTags: [String: URLQueryItem] = [:]

    static func link(_ part: BuildPart, tags: [String: URLQueryItem] = affiliateTags) -> URL? {
        guard var address = URLComponents(string: part.page) else { return nil }
        if let tag = address.host.flatMap({ tags[$0] }) { address.queryItems = (address.queryItems ?? []) + [tag] }
        return address.url
    }
}
