import Foundation

/// Runs already read from Health, kept on the phone so older ones open and draw right away.
/// They're in Caches: never backed up, and iOS may clear them, in which case they're read again.
enum RunFiles {
    private struct Saved: Codable { var numbers: RunNumbers; var places, climbs, heart: Data }

    /// Change the number when the calculations in `RunMath` or the fields in `RunNumbers` change, so runs are worked out again.
    private static let folder: URL = {
        let url = URL.cachesDirectory.appending(path: "runs-1")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    private static func file(_ id: String) -> URL { folder.appending(path: id) }

    static func has(_ id: String) -> Bool { FileManager.default.fileExists(atPath: file(id).path) }

    static func load(_ s: RunSummary) async -> RunDetail? {
        guard let data = try? Data(contentsOf: file(s.id)), let saved = try? PropertyListDecoder().decode(Saved.self, from: data) else { return nil }
        let places: [Double] = unpack(saved.places), climbs: [Float] = unpack(saved.climbs), heart: [Float] = unpack(saved.heart)
        guard places.count == climbs.count else { return nil }
        let points = stride(from: 0, to: places.count - 1, by: 2).map { TrackPoint(lat: places[$0], lon: places[$0 + 1], altitude: Double(climbs[$0]), time: Double(climbs[$0 + 1])) }
        let beats = stride(from: 0, to: heart.count - 1, by: 2).map { HeartSample(time: Double(heart[$0]), bpm: Double(heart[$0 + 1])) }
        return RunDetail(id: s.id, name: s.name, numbers: saved.numbers, points: points, heart: beats, settled: true)
    }

    static func save(_ d: RunDetail) {
        let saved = Saved(numbers: d.numbers, places: pack(d.points.flatMap { [$0.lat, $0.lon] }),
                          climbs: pack(d.points.flatMap { [Float($0.altitude), Float($0.time)] }), heart: pack(d.heart.flatMap { [Float($0.time), Float($0.bpm)] }))
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        try? encoder.encode(saved).write(to: file(d.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Forgets runs that are no longer in Health.
    static func keepOnly(_ ids: Set<String>) async {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !ids.contains(name) { try? FileManager.default.removeItem(at: file(name)) }
    }

    private static func pack<T>(_ v: [T]) -> Data { v.withUnsafeBytes { Data($0) } }
    private static func unpack<T: Numeric>(_ d: Data) -> [T] {
        var out = [T](repeating: 0, count: d.count / MemoryLayout<T>.stride)
        _ = out.withUnsafeMutableBytes { d.copyBytes(to: $0) }
        return out
    }
}
