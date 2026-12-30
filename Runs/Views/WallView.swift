import SwiftUI

/// The home screen: every run as a card, edge to edge. The month at the top follows your scrolling.
struct WallView: View {
    @Environment(HealthStore.self) private var health
    @Environment(LookLibrary.self) private var looks
    @Environment(PrivacySettings.self) private var privacy
    @Environment(RunWatcher.self) private var watcher
    @Environment(\.scenePhase) private var phase
    @AppStorage("randomGrid") private var random = true
    @AppStorage("gridSeed") private var seed = 1
    @State private var showSettings = false
    @State private var open: RunSummary?
    @State private var showFilms = false
    /// From a notification: the month or year to open.
    @State private var filmStart: FilmPeriod?
    @AppStorage("filmKind") private var filmKind = FilmKind.recap
    @AppStorage("heatTheme") private var heatTheme = "ember"
    /// Samples only ever show when you ask for them, and never alongside real runs.
    @State private var wantsSamples = false
    /// Which row is at the top, and where the header ends.
    @State private var row = 0
    @State private var headerBottom = 0.0
    @State private var months: [String: Month] = [:]
    @Namespace private var space

    /// `newest` lends the month its color.
    private struct Month { var name: String; var meters: Double; var count: Int; var newest: RunSummary }

    private var reading: Bool { health.runs.isEmpty && (health.state == .idle || health.state == .loading) }
    private var usingSamples: Bool { wantsSamples && health.runs.isEmpty && !reading }
    private var shown: [RunSummary] { usingSamples ? SampleRuns.summaries : health.runs }
    private var month: Month? { usingSamples ? nil : health.runs.isEmpty ? nil : months[health.runs[min(row * 3, health.runs.count - 1)].id] }
    /// The screen takes the color of the month's newest card, or of your look when every card uses it.
    private var chrome: Chrome {
        guard let run = month?.newest ?? shown.first else { return Chrome() }
        return Chrome(look(for: run))
    }
    /// While films are open, its theme colors the screen.
    private var filmChrome: Chrome { Chrome(HeatTheme.named(heatTheme, looks.current).look) }
    private func look(for run: RunSummary) -> ImageStyle { random ? Card.mixed(run, like: looks.current, seed: seed) : looks.current }
    private func card(_ run: RunSummary) -> Card { Card(run, look: look(for: run), hidden: privacy.hidden, late: health.lateRoutes.contains(run.id)) }

    /// Anything that changes what the cards look like.
    private struct Wall: Equatable { var runs: [RunSummary]; var look: ImageStyle; var random: Bool; var seed: Int; var hidden: Hidden }
    private var wall: Wall {
        var look = ImageStyle(); look.id = UUID(uuid: UUID_NULL)
        // With mixed looks, only these parts of your own look matter.
        if random { look.format = looks.current.format; look.stats = looks.current.stats; look.metric = looks.current.metric } else { look = looks.current }
        return Wall(runs: health.runs, look: look, random: random, seed: seed, hidden: privacy.hidden)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if reading { ProgressView().padding(.top, 120) } else if shown.isEmpty { nothing } else if case .failed = health.state {
                    Text(message).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 3), spacing: 0) {
                    ForEach(shown) { run in
                        let look = look(for: run)
                        Button {
                            if random { looks.use(look) }
                            open = run
                        } label: { RunCard(card: card(run)) }
                            .buttonStyle(.plain)
                            .zoomSource(run.id, space)
                    }
                }
                .onGeometryChange(for: Int.self) { [headerBottom, shape = looks.current.format.size] grid in
                    let height = grid.size.width / 3 * shape.height / shape.width
                    return height > 0 ? max(0, Int((headerBottom - grid.frame(in: .global).minY + 1) / height)) : 0
                } action: { row = $0; DrawQueue.shared.top = shown.isEmpty ? .distantFuture : shown[min($0 * 3, shown.count - 1)].date }
            }
            .safeAreaInset(edge: .top, spacing: 0) { header.onGeometryChange(for: Double.self) { $0.frame(in: .global).maxY } action: { headerBottom = $0 } }
            .safeAreaInset(edge: .bottom) { if random && !shown.isEmpty { shuffle } }
            .background { chrome.ground.ignoresSafeArea().animation(.easeInOut(duration: 0.35), value: chrome) }
            .foregroundStyle(chrome.ink)
            .environment(\.colorScheme, chrome.scheme)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $open) { RunView(runs: shown, start: $0, space: space, mixed: random ? { Card.mixed($0, like: looks.current, seed: seed) } : nil).id($0.id) }
            .navigationDestination(isPresented: $showFilms) { FilmView(runs: shown, start: filmStart) }
            .sheet(isPresented: $showSettings) { SettingsView(runs: shown) }
            .refreshable { await health.load() }
            .task {
                if health.state == .idle { await health.load() }
                await watcher.settle()
            }
            .task(id: watcher.tapped) { await openTapped() }
            .onChange(of: phase) {
                // Health may have been locked when the app was woken in the background.
                if phase == .active, case .failed = health.state { Task { await health.load() } }
            }
            .onChange(of: health.runs, initial: true) { months = Self.months(health.runs) }
        }
        // Before iOS 26 the back button takes its color from here, so match the open card.
        .tint(showFilms ? filmChrome.ink : open == nil ? chrome.ink : Chrome(looks.current).ink)
        // Sets the clock and battery to match. With nothing to show, follow the phone.
        .preferredColorScheme(showFilms ? filmChrome.scheme : open != nil ? Chrome(looks.current).scheme : shown.isEmpty ? nil : chrome.scheme)
        .task(id: wall) { await Backfill.run(health.runs.map(card), health) }
    }

    /// From a notification: the new run, in a look you haven't seen before.
    private func openTapped() async {
        guard let tapped = watcher.tapped else { return }
        showSettings = false
        if open != nil || showFilms { open = nil; showFilms = false; try? await Task.sleep(for: .milliseconds(500)) }
        await health.load()
        if Task.isCancelled { return }
        if case .recap(let period) = tapped {
            if !shown.isEmpty { filmKind = .recap; filmStart = period; showFilms = true }
            watcher.tapped = nil
            return
        }
        let run: RunSummary? = switch tapped { case .run(let id): health.runs.first { $0.id == id }; case .newest: health.runs.first; case .recap: nil }
        if let run { looks.shuffle(); open = run }
        watcher.tapped = nil
    }

    // MARK: Header

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(title.0).font(.system(.largeTitle).weight(.heavy).width(.condensed)).contentTransition(.opacity)
                Text(title.1).font(.subheadline).opacity(0.8).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            if !shown.isEmpty {
                Button { filmStart = nil; showFilms = true } label: { Image(systemName: "film").font(.title3).frame(width: 44, height: 44).contentShape(.circle) }
                    .buttonStyle(.plain)
                    .floating(chrome, in: .circle)
                    .accessibilityLabel("Films")
            }
            Button { showSettings = true } label: { Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44).contentShape(.circle) }
                .buttonStyle(.plain)
                .floating(chrome, in: .circle)
                .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
        // Cards show through faintly as they slide under.
        .background { Rectangle().fill(.ultraThinMaterial).overlay(chrome.ground.opacity(0.82)).ignoresSafeArea() }
        // Only here and on the background: animating the whole screen also moves the grid.
        .animation(.easeInOut(duration: 0.35), value: chrome)
    }

    private var title: (String, String) {
        if reading { return ("Treadmile", "Reading Apple Health") }
        if usingSamples { return ("Sample runs", "Made up, for trying out looks") }
        guard let m = month else { return ("Treadmile", "") }
        let metric = looks.current.metric, distance = String(format: "%.1f", m.meters / (metric ? 1000 : 1609.344))
        return (m.name, "\(distance) \(metric ? "km" : "mi") in \(m.count) \(m.count == 1 ? "run" : "runs")")
    }

    // MARK: Nothing to show

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(message).font(.title3)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { emptyButtons }
                VStack(alignment: .leading, spacing: 10) { emptyButtons }
            }
            .fontWeight(.semibold).lineLimit(1).buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 24)
    }

    @ViewBuilder private var emptyButtons: some View {
        Button { Task { await health.load() } } label: {
            Text("Check again").foregroundStyle(chrome.ground).padding(.horizontal, 20).frame(minHeight: 48).background(chrome.ink, in: .capsule)
        }
        Button { wantsSamples = true } label: {
            Text("Try sample runs").padding(.horizontal, 20).frame(minHeight: 48).background(chrome.quiet, in: .capsule)
        }
    }

    private var message: String {
        switch health.state {
        case .unavailable: "Apple Health isn't available on this device."
        case .failed(let why): "Couldn't read Apple Health. \(why)"
        default: "No runs in Apple Health yet. If you have some, open the Health app, tap your picture, then Apps, and let Treadmile read your data."
        }
    }

    /// Looked up by run, so scrolling doesn't have to work out dates.
    private static func months(_ runs: [RunSummary]) -> [String: Month] {
        let calendar = Calendar.current, year = calendar.component(.year, from: .now)
        var out: [String: Month] = [:]
        for (key, group) in Dictionary(grouping: runs, by: { calendar.dateComponents([.year, .month], from: $0.date) }) {
            let name = key.year == year ? group[0].date.formatted(.dateTime.month(.wide)) : group[0].date.formatted(.dateTime.month(.wide).year())
            let month = Month(name: name, meters: group.reduce(0) { $0 + $1.meters }, count: group.count, newest: group.max { $0.date < $1.date } ?? group[0])
            for run in group { out[run.id] = month }
        }
        return out
    }

    // MARK: Looks

    private var shuffle: some View {
        Button { seed += 1 } label: { Image(systemName: "shuffle").font(.title3.weight(.semibold)).frame(width: 56, height: 56).contentShape(.circle) }
            .buttonStyle(.plain)
            .floating(chrome, in: .circle)
            .accessibilityLabel("New random looks")
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 16).padding(.bottom, 4)
            .sensoryFeedback(.impact(weight: .light), trigger: seed)
    }
}

private struct RunCard: View {
    let card: Card
    @Environment(HealthStore.self) private var health
    @State private var image: UIImage?
    @State private var note: String?

    private var run: RunSummary { card.run }
    private var look: ImageStyle { card.style }

    var body: some View {
        ZStack {
            // The card's own background stands in until the picture is ready.
            Color(look.ground.ui)
            if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) } else if let note {
                Text(note).font(.caption2).multilineTextAlignment(.center).foregroundStyle(Color(look.onGround.ui)).padding(6)
            }
        }
        .aspectRatio(look.format.size.width / look.format.size.height, contentMode: .fit)
        .clipped()
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(run.name), \(run.isSample ? "sample" : run.date.formatted(date: .long, time: .omitted)), \(distance)")
        .accessibilityAddTraits(.isButton)
        .task(id: card) { await draw() }
    }

    private var distance: String { look.metric ? String(format: "%.2f kilometers", run.meters / 1000) : String(format: "%.2f miles", run.meters / 1609.344) }

    private func draw() async {
        do {
            let new = try await card.image(health)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { image = new }; note = nil }
        } catch {
            if Task.isCancelled || error is CancellationError { return }
            image = nil
            note = error.localizedDescription
        }
    }
}
