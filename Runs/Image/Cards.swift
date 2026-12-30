import CryptoKit
import Network
import UIKit

/// The small pictures on the wall: which look each run gets, and drawing and keeping them.
struct Card: Equatable {
    var run: RunSummary
    var style: ImageStyle
    var hidden: Hidden
    /// The route turned up after the card was first drawn.
    var late = false

    /// Just the lead number and the date, larger and without labels, because more is too small to read at this size.
    init(_ run: RunSummary, look: ImageStyle, hidden: Hidden, late: Bool = false) {
        var s = look
        let lead = look.stats.first ?? .distance
        s.stats = lead == .date ? [.date] : [lead, .date]
        s.leadSize *= 1.25; s.statSize *= 1.25; s.showLabels = false
        self.run = run; style = s; self.hidden = hidden; self.late = late
    }

    /// A mix of colors, font, map and border picked for this run. It stays put until you shuffle.
    static func mixed(_ run: RunSummary, like current: ImageStyle, seed: Int) -> ImageStyle {
        var base = ImageStyle()
        base.format = current.format; base.stats = current.stats; base.metric = current.metric
        var g = SeededGenerator(run.id.utf8.reduce(seed &* 7919) { ($0 &* 31 &+ Int($1)) & 0xFFFF_FFFF })
        return base.shuffled(using: &g)
    }

    /// The saved picture, or a new one. `quietly` waits until nothing on screen needs drawing.
    @MainActor func image(_ health: HealthStore, quietly: Bool = false) async throws -> UIImage {
        let file = await CardFiles.file(for: self)
        if let saved = await CardFiles.load(file) { return saved }
        // Only a few at a time, so fast scrolling doesn't flood Health and Apple Maps.
        await DrawQueue.shared.enter(run.date, quietly: quietly)
        defer { DrawQueue.shared.leave() }
        try Task.checkCancellation()
        let detail = try await health.detail(for: run, remember: !quietly)
        let new = try await ShareImage.make(run: detail, style: style, hidden: hidden, width: 450)
        // A run that just finished may still be missing its route or heart rate.
        if detail.settled { await CardFiles.save(new, to: file) }
        return new
    }
}

/// Finished cards, kept in Caches like `RunFiles`.
enum CardFiles {
    /// Change the number when `ShareImage` draws differently, so cards are drawn again.
    private static let folder: URL = {
        let url = URL.cachesDirectory.appending(path: "cards-5")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private struct Key: Encodable { var run: String; var style: ImageStyle; var hidden: Hidden; var locale: String; var meters: Double? }

    /// Named after everything that affects the picture.
    static func file(for c: Card) async -> URL {
        var style = c.style; style.id = UUID(uuid: UUID_NULL); style.name = ""
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let key = Key(run: c.run.id, style: style, hidden: c.hidden, locale: Locale.current.identifier, meters: c.run.sensorMeters)
        let hash = SHA256.hash(data: (try? encoder.encode(key)) ?? Data())
        return folder.appending(path: hash.map { String(format: "%02x", $0) }.joined())
    }

    static func has(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }
    static func load(_ file: URL) async -> UIImage? {
        guard let data = try? Data(contentsOf: file), let image = UIImage(data: data) else { return nil }
        return await image.byPreparingForDisplay() ?? image
    }
    static func save(_ image: UIImage, to file: URL) async { try? image.jpegData(compressionQuality: 0.88)?.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }

    /// Called when the privacy settings change, so no picture of a hidden place is left behind.
    static func removeAll() { keepOnly([]) }
    static func keepOnly(_ files: Set<String>) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !files.contains(name) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }
}

/// Three cards at once for what's on screen, from the top down. Background work gets one place, and only when nobody else is waiting.
@MainActor final class DrawQueue {
    static let shared = DrawQueue()
    private var active = 0
    private var waiting: [(date: Date, go: CheckedContinuation<Void, Never>)] = []
    /// The date of the first run in view. Runs go from newest to oldest down the wall.
    var top = Date.distantFuture
    private var quiet: [CheckedContinuation<Void, Never>] = []

    func enter(_ date: Date, quietly: Bool = false) async {
        if active < (quietly ? 1 : 3) { active += 1; return }
        await withCheckedContinuation { if quietly { quiet.append($0) } else { waiting.append((date, $0)) } }
    }
    /// Hands the place straight to the next in line: the closest one below the top of the screen, then those above it.
    func leave() {
        let next = waiting.indices.min { rank(waiting[$0].date) < rank(waiting[$1].date) }
        if let next { waiting.remove(at: next).go.resume() } else if active == 1, !quiet.isEmpty { quiet.removeFirst().resume() } else { active -= 1 }
    }
    private func rank(_ date: Date) -> (Int, TimeInterval) { (date <= top ? 0 : 1, abs(top.timeIntervalSince(date))) }
}

/// Gets every run ready ahead of time, newest first: first its data, then its card in the look it has on the wall.
@MainActor enum Backfill {
    private static let network: NWPathMonitor = { let m = NWPathMonitor(); m.start(queue: .global(qos: .utility)); return m }()

    static func run(_ cards: [Card], _ health: HealthStore) async {
        guard !cards.isEmpty else { return }
        _ = network.currentPath
        // Let the screen draw first. This also skips looks you only pass through while editing.
        guard await pause(1.5) else { return }
        // Asks iOS for a little more time if you leave the app partway. What's left continues next time.
        let app = UIApplication.shared
        var extra = UIBackgroundTaskIdentifier.invalid
        extra = app.beginBackgroundTask { app.endBackgroundTask(extra); extra = .invalid }
        defer { if extra != .invalid { app.endBackgroundTask(extra) } }

        for card in cards {
            if Task.isCancelled { return }
            await health.prepare(card.run)
        }
        await RunFiles.keepOnly(Set(cards.map(\.run.id)))

        var names: Set<String> = [], misses = 0
        for card in cards {
            let file = await CardFiles.file(for: card)
            names.insert(file.lastPathComponent)
            if CardFiles.has(file) { continue }
            // Cards need maps, which use data and battery, so be polite about when.
            while busy { guard await pause(20) else { return } }
            do { _ = try await card.image(health, quietly: true); misses = 0 } catch {
                if Task.isCancelled { return }
                misses += 1
                // Several in a row means Apple Maps or Health isn't available. Cards still draw as you reach them.
                if misses == 5 { return }
                guard await pause(5) else { return }
            }
            if Task.isCancelled { return }
        }
        let keep = names
        await Task.detached(priority: .utility) { CardFiles.keepOnly(keep) }.value
    }

    private static var busy: Bool {
        let p = ProcessInfo.processInfo, path = network.currentPath
        return p.isLowPowerModeEnabled || p.thermalState == .serious || p.thermalState == .critical || path.isExpensive || path.isConstrained
    }
    /// False if it was cancelled while waiting.
    private static func pause(_ seconds: Double) async -> Bool { (try? await Task.sleep(for: .seconds(seconds))) != nil }
}
