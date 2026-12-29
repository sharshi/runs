import SwiftUI

/// One run, full screen. The screen takes on the card's background. Swipe sideways for the runs before and after.
struct RunView: View {
    let runs: [RunSummary]
    let space: Namespace.ID
    /// Each run's own look, or nil when every run uses yours.
    let mixed: ((RunSummary) -> ImageStyle)?
    @Environment(HealthStore.self) private var health
    @Environment(LookLibrary.self) private var looks
    @Environment(PrivacySettings.self) private var privacy
    @Environment(\.accessibilityReduceMotion) private var still

    /// Where the pages are scrolled. It can be empty for a moment while they resize, so everything else goes by `front`.
    @State private var current: String?
    @State private var front: String
    @State private var posters: [String: Poster]
    @State private var tool: Tool?
    /// Looks as you left them on runs you've swiped away from.
    @State private var left: [String: ImageStyle] = [:]

    init(runs: [RunSummary], start: RunSummary, space: Namespace.ID, mixed: ((RunSummary) -> ImageStyle)?) {
        self.runs = runs; self.space = space; self.mixed = mixed
        _current = State(initialValue: start.id)
        _front = State(initialValue: start.id)
        _posters = State(initialValue: [start.id: Poster(start)])
    }

    enum Tool: String, CaseIterable, Identifiable {
        case looks = "Looks", numbers = "Numbers", map = "Map", text = "Text", route = "Route", frame = "Frame"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .looks: "swatchpalette"
            case .numbers: "number"
            case .map: "map"
            case .text: "textformat"
            case .route: "point.topleft.down.to.point.bottomright.curvepath"
            case .frame: "viewfinder"
            }
        }
    }

    private struct Change: Equatable { var run: String; var ask: Poster.Ask }

    private var index: Int { runs.firstIndex { $0.id == front } ?? 0 }
    private var summary: RunSummary { runs[index] }
    private var poster: Poster? { posters[summary.id] }
    private var ask: Poster.Ask { ask(runs[index]) }
    private func ask(_ run: RunSummary) -> Poster.Ask {
        .init(style: run.id == front ? looks.current : look(for: run), hidden: privacy.hidden)
    }
    private func look(for run: RunSummary) -> ImageStyle { mixed.map { looks.fitted(left[run.id] ?? $0(run)) } ?? looks.current }
    private var chrome: Chrome { Chrome(looks.current) }

    var body: some View {
        VStack(spacing: 0) {
            pages
            if let tool {
                tray(tool)
                    .frame(height: tool == .looks ? 226 : 300)
                    .background(StayOpen())
                    .transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
            tools
        }
        .foregroundStyle(chrome.ink)
        .tint(chrome.ink)
        .background { chrome.ground.ignoresSafeArea() }
        .environment(\.chrome, chrome)
        .environment(\.colorScheme, chrome.scheme)
        .toolbar { bar }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(chrome.scheme, for: .navigationBar)
        .animation(.easeInOut(duration: 0.3), value: looks.current.ground)
        .sensoryFeedback(.selection, trigger: tool)
        .sensoryFeedback(.impact(weight: .light), trigger: looks.current.id)
        .zoomTarget(summary.id, space)
        .task(id: Change(run: front, ask: ask)) { await refresh() }
    }

    @ToolbarContentBuilder private var bar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(summary.name).font(.headline)
                Text(summary.isSample ? "Sample" : summary.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())).font(.caption)
            }
            .foregroundStyle(chrome.ink)
            .accessibilityElement(children: .combine)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Undo", systemImage: "arrow.uturn.backward") { looks.undo() }.disabled(!looks.canUndo)
            Button("Shuffle", systemImage: "shuffle") { looks.shuffle() }
            if let image = poster?.image, poster?.drawing == false, poster?.rough == false {
                ShareLink(item: Image(uiImage: image), preview: SharePreview(summary.name, image: Image(uiImage: image)))
            } else {
                Button("Share", systemImage: "square.and.arrow.up") {}.disabled(true)
            }
        }
    }

    private var pages: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(runs) { run in
                    PosterPage(name: run.name, poster: posters[run.id]) { posters[run.id]?.retry(health) }
                        .containerRelativeFrame([.horizontal, .vertical])
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
        .onChange(of: current) {
            guard let current, current != front, let next = runs.first(where: { $0.id == current }) else { return }
            if mixed != nil {
                left[front] = looks.current
                looks.turn(to: look(for: next))
            }
            front = current
        }
        .plainTopEdge()
    }

    private var tools: some View {
        HStack(spacing: 0) {
            ForEach(Tool.allCases) { t in
                let chosen = t == tool
                Button { withAnimation(still ? nil : .snappy(duration: 0.3)) { tool = chosen ? nil : t } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
                        Text(t.rawValue).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(chosen ? chrome.filled : .clear, in: .rect(cornerRadius: 14))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityHint(chosen ? "Closes the panel" : "Opens the panel")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 8).padding(.top, 6)
    }

    @ViewBuilder private func tray(_ tool: Tool) -> some View {
        @Bindable var looks = looks
        switch tool {
        case .looks: LooksTray(run: poster?.run)
        case .numbers: NumbersTray(style: $looks.current, numbers: poster?.run?.numbers)
        case .map: MapTray(style: $looks.current)
        case .text: TextTray(style: $looks.current)
        case .route: RouteTray(style: $looks.current, hideEnds: privacy.hideEnds)
        case .frame: FrameTray(style: $looks.current)
        }
    }

    /// Draws the run in front right away, then its neighbors once things settle, and lets go of the rest.
    private func refresh() async {
        let here = index, near = [here, here - 1, here + 1].filter(runs.indices.contains)
        for i in near where posters[runs[i].id] == nil { posters[runs[i].id] = Poster(runs[i]) }
        posters[runs[here].id]?.draw(ask, health)
        try? await Task.sleep(for: .milliseconds(500))
        if Task.isCancelled { return }
        let keep = Set(near.map { runs[$0].id })
        for id in posters.keys where !keep.contains(id) { posters[id] = nil }
        for i in near.dropFirst() { posters[runs[i].id]?.draw(ask(runs[i]), health) }
    }
}

/// One run's full-size picture. Always works toward the newest request and skips any it can't keep up with,
/// so colors change while you drag.
@MainActor @Observable
final class Poster {
    struct Ask: Equatable { var style: ImageStyle; var hidden: Hidden }

    let summary: RunSummary
    private(set) var run: RunDetail?
    private(set) var image: UIImage?
    private(set) var problem: String?
    private(set) var drawing = false
    /// True while checking whether the route has arrived.
    private(set) var waiting = false
    @ObservationIgnored private var wanted: Ask?
    @ObservationIgnored private var done: Ask?
    /// The picture is a quick stand-in from a loaded map. The exact one follows once the slider rests.
    private(set) var rough = false
    @ObservationIgnored private var sketched: Ask?
    @ObservationIgnored private var exact: Task<Void, Never>?

    init(_ summary: RunSummary) { self.summary = summary }

    func retry(_ health: HealthStore) { exact?.cancel(); exact = nil; done = nil; if let wanted { draw(wanted, health) } }

    func draw(_ ask: Ask, _ health: HealthStore) {
        if ask != wanted { exact?.cancel(); exact = nil }
        wanted = ask
        guard !drawing, exact == nil, ask != done || rough else { return }
        drawing = true
        Task {
            while let next = wanted, next != done || rough {
                // A change that moves things needs a new map. Show it on the old one now, and fetch the exact one after.
                if let done, let run, next != done, !next.style.onlyRecolors(done.style) {
                    if next == sketched { settle(next, run); break }
                    if let quick = try? await ShareImage.make(run: run, style: next.style, hidden: next.hidden, width: 720, sketch: true) { image = quick; rough = true; problem = nil }
                    sketched = next
                    continue
                }
                do {
                    if run == nil { run = try await health.detail(for: summary) }
                    if let run { image = try await ShareImage.make(run: run, style: next.style, hidden: next.hidden); problem = nil }
                } catch {
                    image = nil; problem = error.localizedDescription
                }
                done = next; rough = false; sketched = nil
            }
            drawing = false
            if run?.awaitingRoute == true && !waiting { waitForRoute(health) }
        }
    }

    private func settle(_ next: Ask, _ run: RunDetail) {
        exact = Task {
            try? await Task.sleep(for: .milliseconds(120))
            if Task.isCancelled { return }
            let made = await Task { try await ShareImage.make(run: run, style: next.style, hidden: next.hidden) }.result
            // You moved on meanwhile; a newer one is on its way.
            if Task.isCancelled || wanted != next { return }
            switch made {
            case .success(let new): image = new; problem = nil
            case .failure(let error): image = nil; problem = error.localizedDescription
            }
            done = next; rough = false; sketched = nil; exact = nil
        }
    }

    /// Checks every few seconds for two minutes, then leaves the run drawn without a map.
    private func waitForRoute(_ health: HealthStore) {
        waiting = true
        Task { [weak self, summary] in
            for _ in 0..<24 {
                try? await Task.sleep(for: .seconds(5))
                if self == nil { return }
                guard let new = try? await health.detail(for: summary), !new.awaitingRoute else { continue }
                self?.run = new
                self?.retry(health)
                break
            }
            self?.waiting = false
        }
    }
}

private struct PosterPage: View {
    let name: String
    let poster: Poster?
    let retry: () -> Void
    @Environment(\.chrome) private var chrome

    var body: some View {
        ZStack {
            if let image = poster?.image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 6))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .accessibilityLabel("Card for \(name)")
                    .accessibilityAddTraits(.isImage)
                    // Under the card, so it doesn't cover a number.
                    .overlay(alignment: .bottom) {
                        if poster?.waiting == true { Text("Waiting for the route").font(.footnote.weight(.semibold)).fixedSize().alignmentGuide(.bottom) { $0[.top] - 4 } }
                    }
            } else if let problem = poster?.problem {
                VStack(spacing: 14) {
                    Text(problem).multilineTextAlignment(.center)
                    Button("Try again", action: retry).fontWeight(.semibold).padding(.horizontal, 18).frame(minHeight: 44).background(chrome.quiet, in: .capsule).buttonStyle(.plain)
                }
                .padding(32)
            } else { ProgressView().tint(chrome.ink) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
