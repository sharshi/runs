import Foundation
import Observation

@MainActor @Observable
final class PrivacySettings {
    private(set) var hidden: Hidden

    var hideEnds: Bool { get { hidden.ends } set { change { $0.ends = newValue } } }
    var home: HomeZone? { get { hidden.home } set { change { $0.home = newValue } } }

    /// Every picture made so far may show something that's now hidden, so they all go.
    func change(_ edit: (inout Hidden) -> Void) {
        var new = hidden
        edit(&new)
        guard new != hidden else { return }
        hidden = new
        let store = UserDefaults.standard
        store.set(new.ends, forKey: "hideEnds")
        store.set(new.home.flatMap { try? JSONEncoder().encode($0) }, forKey: "home")
        store.set(try? JSONEncoder().encode(new.roads), forKey: "hiddenRoads")
        CardFiles.removeAll(); Film.removeAll()
    }

    init() {
        func read<T: Decodable>(_ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        hidden = Hidden(home: read("home"), roads: read("hiddenRoads") ?? [], ends: UserDefaults.standard.object(forKey: "hideEnds") as? Bool ?? true)
    }
}

/// The look in use, plus every look you've saved. The look in use carries over to every run.
@MainActor @Observable
final class LookLibrary {
    var current: ImageStyle {
        didSet {
            guard current != oldValue else { return }
            // One drag of a slider is many small changes. Keep only where it started, so Undo takes back the whole drag.
            if !undoing && Date.now.timeIntervalSince(lastChange) > 0.6 { history.append(oldValue); if history.count > 50 { history.removeFirst() } }
            lastChange = undoing ? .distantPast : .now
            save()
        }
    }
    private(set) var saved: [ImageStyle]
    private var history: [ImageStyle] = []
    @ObservationIgnored private var lastChange = Date.distantPast
    @ObservationIgnored private var undoing = false
    var canUndo: Bool { !history.isEmpty }

    private static let file = URL.documentsDirectory.appending(path: "Looks.json")

    init() {
        let list = (try? Data(contentsOf: Self.file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] } ?? []
        let looks = list.compactMap { item in (try? JSONSerialization.data(withJSONObject: item)).flatMap(ImageStyle.decode) }
        // The first entry is the look in use; the rest are saved looks.
        current = looks.first ?? ImageStyle.starters[0]
        saved = looks.isEmpty ? ImageStyle.starters : Array(looks.dropFirst())
    }

    /// Switches look but keeps the size and stats already chosen.
    func use(_ look: ImageStyle) {
        step { current = fitted(look) }
    }
    /// Moves on to another run's look. Undo then only covers changes made to that run.
    func turn(to look: ImageStyle) {
        undoing = true; current = fitted(look); undoing = false
        history.removeAll()
    }
    /// The look with the size, stats and units already chosen.
    func fitted(_ look: ImageStyle) -> ImageStyle {
        var next = look
        next.format = current.format; next.stats = current.stats; next.metric = current.metric
        return next
    }
    func shuffle() { step { current = current.shuffled() } }
    func undo() {
        guard let last = history.popLast() else { return }
        undoing = true; current = last; undoing = false
    }
    /// Makes one change its own Undo step, however soon it follows the last one.
    func step(_ change: () -> Void) { lastChange = .distantPast; change(); lastChange = .distantPast }

    func saveCurrent(as name: String) {
        var look = current
        look.id = UUID(); look.name = name.isEmpty ? "Look \(saved.count + 1)" : name
        saved.insert(look, at: 0)
        // Only the name changes, so there's nothing to undo.
        undoing = true; current = look; undoing = false
        save()
    }
    func updateSaved() {
        guard let i = saved.firstIndex(where: { $0.id == current.id }) else { return }
        saved[i] = current
        save()
    }
    func delete(_ look: ImageStyle) { saved.removeAll { $0.id == look.id }; save() }
    var missingStarters: Bool { !starterGaps.isEmpty }
    func restoreStarters() { saved += starterGaps; save() }
    private var starterGaps: [ImageStyle] { ImageStyle.starters.filter { s in !saved.contains { $0.id == s.id || $0.name == s.name } } }

    private func save() { try? JSONEncoder().encode([current] + saved).write(to: Self.file, options: .atomic) }
}
