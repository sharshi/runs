import AVFoundation
import CoreLocation
import SwiftUI

/// A month, or a whole year when `month` is nil.
struct FilmPeriod: Hashable {
    var year: Int
    var month: Int?

    func contains(_ date: Date) -> Bool {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return c.year == year && (month == nil || c.month == month)
    }
    var before: FilmPeriod { month.map { $0 == 1 ? FilmPeriod(year: year - 1, month: 12) : FilmPeriod(year: year, month: $0 - 1) } ?? FilmPeriod(year: year - 1) }
    var finished: Bool { Calendar.current.date(from: DateComponents(year: month == nil ? year + 1 : year, month: month.map { $0 + 1 } ?? 1)).map { $0 <= .now } ?? false }
    var name: String { month.map { Calendar.current.standaloneMonthSymbols[$0 - 1] } ?? String(year) }
}

enum FilmKind: String { case recap, heat }

/// Films of a month or a year: a recap of every run, or a heat map of one area. Pick a theme first; the film plays as it's made, then can be replayed and shared.
struct FilmView: View {
    /// Newest first.
    let runs: [RunSummary]
    @Environment(HealthStore.self) private var health
    @Environment(LookLibrary.self) private var looks
    @Environment(PrivacySettings.self) private var privacy
    @Environment(\.scenePhase) private var phase

    private struct Load: Equatable { var period: FilmPeriod; var kind: FilmKind }
    private struct Look: Equatable { var ready: String?; var theme: HeatTheme; var metric: Bool }
    private struct Area: Identifiable { var id: String; var name: String?; var runs: [HeatRun] }

    @State private var period: FilmPeriod
    /// The chosen year's runs. Read once, so changing the month is instant.
    @State private var loaded: (year: Int, runs: [HeatRun])?
    @State private var progress = 0.0
    @AppStorage("filmKind") private var kind = FilmKind.recap
    /// The period's runs, for the recap.
    @State private var chosen: [HeatRun] = []
    /// The recap's last page, to try themes on.
    @State private var page: CGImage?
    @State private var areas: [Area] = []
    @State private var area: String?
    @AppStorage("heatTheme") private var themeID = "ember"
    /// Off while you're choosing, on from the moment you ask for the film.
    @State private var making = false
    @State private var frame: CGImage?
    @State private var film: URL?
    @State private var player: AVPlayer?
    @State private var problem: String?
    /// Raised to make the film again.
    @State private var round = 0
    /// You left the app while the film was being made.
    @State private var wasAway = false
    private let dates: [Int: Set<Int>]
    private var theme: HeatTheme { .named(themeID, looks.current) }
    private var chrome: Chrome { Chrome(theme.look) }

    init(runs: [RunSummary], start: FilmPeriod? = nil) {
        self.runs = runs
        var dates: [Int: Set<Int>] = [:]
        for run in runs {
            let c = Calendar.current.dateComponents([.year, .month], from: run.date)
            dates[c.year ?? 0, default: []].insert(c.month ?? 1)
        }
        // The made-up year covers every month so far.
        if runs.first?.isSample == true, let year = dates.keys.max() { dates = [year: Set(1...(dates[year]?.max() ?? 1))] }
        self.dates = dates
        _period = State(initialValue: start.flatMap { s in dates[s.year].flatMap { s.month == nil || $0.contains(s.month!) ? s : nil } } ?? FilmPeriod(year: dates.keys.max() ?? Calendar.current.component(.year, from: .now), month: nil))
    }

    var body: some View {
        VStack(spacing: 10) {
            screen.frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 6) {
                themes
                if areas.count > 1 { Choice(nil, $area, areas.enumerated().map { i, a in (Optional(a.id), Text("\(a.name ?? "Area \(i + 1)"), \(a.runs.count)")) }) }
                if dates.count > 1 { Choice(nil, year, dates.keys.sorted(by: >).map { ($0, Text(String($0))) }) }
                Choice(nil, $period, [(FilmPeriod(year: period.year, month: nil), Text("All year"))] + months)
            }
            .padding(.horizontal, 16).padding(.bottom, 6)
        }
        .foregroundStyle(chrome.ink)
        .tint(chrome.ink)
        .background { chrome.ground.ignoresSafeArea() }
        .environment(\.chrome, chrome)
        .environment(\.colorScheme, chrome.scheme)
        .toolbar {
            // In the title's place, to leave the film more room.
            ToolbarItem(placement: .principal) {
                Picker("Film", selection: $kind) { Text("Recap").tag(FilmKind.recap); Text("Heat map").tag(FilmKind.heat) }.pickerStyle(.segmented).fixedSize()
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Play again", systemImage: "arrow.counterclockwise") { replay() }.disabled(player == nil)
                if let film { ShareLink(item: film) } else { Button("Share", systemImage: "square.and.arrow.up") {}.disabled(true) }
            }
        }
        .navigationTitle(kind == .recap ? "Recap" : "Heat map").navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(chrome.scheme, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: period)
        .task(id: Load(period: period, kind: kind)) { await sort() }
        .task(id: Look(ready: chosen.first.map { "\($0.date) \(chosen.count)" }, theme: theme, metric: looks.current.metric)) { await drawPage() }
        .sensoryFeedback(.selection, trigger: themeID)
        .animation(.easeInOut(duration: 0.3), value: themeID)
        .task(id: making ? round : -1) { if making { await play() } }
        .onChange(of: themeID) { choose() }
        .onChange(of: area) { choose() }
        .onChange(of: phase) {
            // iOS stops video work when you leave the app, so start over when you're back.
            if phase == .background { wasAway = true }
            if phase == .active, making, film == nil, problem != nil { round += 1 }
        }
    }

    private var year: Binding<Int> { Binding(get: { period.year }, set: { period = FilmPeriod(year: $0, month: nil) }) }
    private var months: [(FilmPeriod, Text)] {
        (dates[period.year] ?? []).sorted(by: >).map { (FilmPeriod(year: period.year, month: $0), Text(Calendar.current.standaloneMonthSymbols[$0 - 1])) }
    }

    @ViewBuilder private var screen: some View {
        if let problem {
            VStack(spacing: 16) {
                Text(problem).multilineTextAlignment(.center)
                if making { Button("Try again") { round += 1 }.fontWeight(.semibold).padding(.horizontal, 20).frame(minHeight: 48).background(chrome.quiet, in: .capsule).buttonStyle(.plain) }
            }
            .padding(.horizontal, 32)
        } else if frame != nil || player != nil {
            ZStack {
                if let frame { Image(decorative: frame, scale: 1).resizable() }
                if let player { Player(player: player) }
            }
            .aspectRatio(Film.size, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 12))
            .accessibilityElement()
            .accessibilityLabel(kind == .recap ? "Recap of your runs" : "Heat map of your runs")
        } else if let chosen = areas.first(where: { $0.id == area }) {
            Preview(runs: chosen.runs, theme: theme)
                .id(chosen.id)
                .aspectRatio(Film.size, contentMode: .fit)
                .overlay(alignment: .bottom) { make }
        } else if kind == .recap, !chosen.isEmpty, let page {
            Image(decorative: page, scale: 1).resizable()
                .aspectRatio(Film.size, contentMode: .fit)
                .overlay(alignment: .bottom) { make }
        } else {
            VStack(spacing: 12) {
                ProgressView(value: progress).frame(width: 180)
                Text(progress < 1 ? "Reading your runs" : kind == .heat ? "Finding where you ran" : "Drawing them").font(.subheadline)
            }
        }
    }

    @ViewBuilder private var make: some View {
        if making { ProgressView(kind == .heat ? "Loading the map" : "Starting").tint(chrome.ink).padding(.bottom, 24) } else {
            Button { making = true; round += 1 } label: {
                Label("Make the film", systemImage: "play.fill").fontWeight(.semibold).foregroundStyle(chrome.ground)
                    .padding(.horizontal, 24).frame(minHeight: 52).background(chrome.ink, in: .capsule).contentShape(.capsule)
            }
            .buttonStyle(.plain).padding(.bottom, 16)
        }
    }

    /// Each theme in its own colors.
    private var themes: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(HeatTheme.all(looks.current)) { t in
                    let chosen = t.id == themeID
                    Button { themeID = t.id } label: {
                        HStack(spacing: 8) {
                            Capsule().fill(LinearGradient(colors: t.ramp.map { Color($0.ui) }, startPoint: .leading, endPoint: .trailing)).frame(width: 30, height: 10)
                            Text(t.name).lineLimit(1)
                        }
                        .foregroundStyle(Color(t.ink.ui))
                        .padding(.horizontal, 14).frame(minHeight: 46)
                        .background(Color(t.ground.ui), in: .rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.ink.opacity(chosen ? 1 : 0.25), lineWidth: chosen ? 2.5 : 1) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
    }

    /// Back to choosing. Nothing is made until you ask.
    private func choose() { making = false; frame = nil; film = nil; player = nil; if area != nil || !chosen.isEmpty { problem = nil } }

    private func replay() { player?.seek(to: .zero); player?.play() }

    // MARK: Runs

    /// Reads the year if needed, then picks out the period. For the heat map, groups its runs by place.
    private func sort() async {
        making = false; area = nil; areas = []; chosen = []; page = nil; frame = nil; film = nil; player = nil; problem = nil
        if loaded?.year != period.year {
            loaded = nil; progress = 0
            guard let read = await read(period.year) else { return }
            loaded = (period.year, read)
        }
        progress = 1
        let month = period.month, mine = (loaded?.runs ?? []).filter { period.contains($0.date) }
        if kind == .recap {
            if mine.isEmpty { problem = "No runs here." } else { chosen = mine }
            return
        }
        let chosen = mine.filter { !$0.pieces.isEmpty }
        guard !chosen.isEmpty else { problem = "No runs with a GPS route here."; return }
        let groups = await Task.detached { HeatMath.areas(chosen.map { HeatMath.middle($0.pieces.flatMap { $0 }) }) }.value
        if Task.isCancelled { return }
        var found = groups.enumerated().map { i, g in Area(id: "\(period.year)-\(month ?? 0)-\(i)", name: nil, runs: g.map { chosen[$0] }) }
        // The first film's name is needed right away, the others can follow.
        found[0].name = await Places.name(found[0].runs)
        if Task.isCancelled { return }
        areas = found; area = found[0].id
        for i in found.indices.dropFirst() {
            let name = await Places.name(found[i].runs)
            if Task.isCancelled { return }
            areas[i].name = name
        }
    }

    /// Nil if you moved on to another year.
    private func read(_ year: Int) async -> [HeatRun]? {
        let wanted = runs.filter { Calendar.current.component(.year, from: $0.date) == year }
        var details: [RunDetail] = []
        for (i, run) in wanted.enumerated() {
            if Task.isCancelled { return nil }
            if let d = try? await health.detail(for: run, remember: false) { details.append(d) } else {
                // Couldn't be read just now. It still counts, drawn as laps.
                var n = RunNumbers(); n.date = run.date; n.meters = run.meters; n.seconds = run.seconds
                details.append(RunDetail(id: run.id, name: run.name, numbers: n, points: []))
            }
            progress = Double(i + 1) / Double(wanted.count) * 0.99
        }
        let sample = wanted.first?.isSample == true
        if sample { details = SampleRuns.manyTimes(details) }
        let all = details, hidden = privacy.hidden, metric = looks.current.metric
        return await Task.detached(priority: .userInitiated) { Self.trace(all, hidden: hidden, busy: hidden.ends && !sample, metric: metric) }.value
    }

    /// What may be shown of each run, oldest first. Works from the whole year, so every month hides the same places.
    nonisolated private static func trace(_ details: [RunDetail], hidden: Hidden, busy: Bool, metric: Bool) -> [HeatRun] {
        let busy = busy ? Privacy.busyEnds(details.flatMap { d in [d.points.first, d.points.last].compactMap { $0 }.filter { !hidden.painted($0) }.map { HeatMath.Spot(lat: $0.lat, lon: $0.lon) } }) : []
        return details.map { d -> HeatRun in
            var pieces: [[HeatMath.Spot]] = []
            for part in hidden.visible(d.points, seed: d.seed) {
                var piece: [HeatMath.Spot] = [], last: TrackPoint?
                for p in part {
                    if busy.contains(where: { $0.contains(p) }) { if piece.count > 1 { pieces.append(piece) }; piece = []; last = nil; continue }
                    // A point every 12 m is plenty here.
                    if let l = last, RunMath.meters(l, p) < 12 { continue }
                    piece.append(HeatMath.Spot(lat: p.lat, lon: p.lon)); last = p
                }
                if piece.count > 1 { pieces.append(piece) }
            }
            // The same stand-in the cards use when there's no route to show.
            let art = pieces.isEmpty ? IndoorArt.make(.heart, numbers: d.numbers, heart: d.heart, format: .post, metric: metric).lines : []
            return HeatRun(date: d.numbers.date, meters: d.numbers.meters, seconds: d.numbers.seconds, art: art, pieces: pieces)
        }
        .sorted { $0.date < $1.date }
    }

    // MARK: Film

    private func recap() -> RecapFilm {
        let calendar = Calendar.current, p = period, before = p.before
        let earlier = runs.filter { before.contains($0.date) }.reduce(0) { $0 + $1.meters }
        var facts = RecapMath.facts(chosen.map { .init(month: calendar.component(.month, from: $0.date), meters: $0.meters, seconds: $0.seconds) }, wholeYear: p.month == nil, finished: p.finished,
                                    before: (before.name, earlier), metric: looks.current.metric) { calendar.standaloneMonthSymbols[$0 - 1] }
        if runs.first?.isSample == true { facts.1 = "Made-up sample runs" }
        let thisYear = p.year == calendar.component(.year, from: .now)
        return RecapFilm(runs: chosen, title: p.month == nil || thisYear ? p.name : "\(p.name) \(p.year)", wholeYear: p.month == nil, facts: facts, metric: looks.current.metric, theme: theme)
    }

    private func drawPage() async {
        guard kind == .recap, !chosen.isEmpty else { page = nil; return }
        let plan = recap(), new = await Task.detached(priority: .userInitiated) { plan.preview() }.value
        if !Task.isCancelled { page = new }
    }

    private func play() async {
        frame = nil; film = nil; player = nil; problem = nil; wasAway = false
        do {
            guard let url = try await kind == .recap ? recap().make(show: { if !Task.isCancelled { frame = $0 } }) : heat() else { return }
            if Task.isCancelled { return }
            film = url
            player = AVPlayer(url: url)
            // Starts at the end, where the live one stopped.
            await player?.seek(to: .positiveInfinity)
        } catch {
            if Task.isCancelled { return }
            // The encoder can also report the stop only once you're back.
            if wasAway { round += 1 } else { problem = error.localizedDescription }
        }
    }

    private func heat() async throws -> URL? {
        guard let chosen = areas.first(where: { $0.id == area }) else { return nil }
        let runs = chosen.runs, when = period.month.map { Calendar.current.standaloneMonthSymbols[$0 - 1] + " \(period.year)" } ?? "\(period.year)"
        let usual = await Task.detached(priority: .userInitiated) { HeatMath.usual(runs.map { Self.filled($0.pieces) }) }.value
        if Task.isCancelled { return nil }
        let sample = self.runs.first?.isSample == true
        let plan = HeatFilm(runs: runs, usual: usual, place: sample ? "made-up sample runs" : chosen.name.map { "in \($0), \(when)" } ?? "in \(when)", wholeYear: period.month == nil, metric: looks.current.metric, theme: theme)
        return try await plan.make { if !Task.isCancelled { frame = $0 } }
    }

    /// Adds points along long straight stretches, so routes are compared evenly.
    nonisolated private static func filled(_ pieces: [[HeatMath.Spot]]) -> [HeatMath.Spot] {
        pieces.flatMap { p in
            zip(p, p.dropFirst()).flatMap { a, b in
                let n = max(1, Int(HeatMath.meters(a, b) / 20))
                return (0..<n).map { HeatMath.Spot(lat: a.lat + (b.lat - a.lat) * Double($0) / Double(n), lon: a.lon + (b.lon - a.lon) * Double($0) / Double(n)) }
            }
        }
    }
}

/// The area's runs in the theme's colors, without the map, so trying themes is instant.
private struct Preview: View {
    let theme: HeatTheme
    private let lines: [Path]

    init(runs: [HeatRun], theme: HeatTheme) {
        self.theme = theme
        // The newest are plenty for an impression.
        let some = runs.suffix(80), rect = HeatFilm.frame(some.flatMap(\.pieces), in: CGRect(x: 80, y: 260, width: 920, height: 1180), spare: 0.003)
        let ground = HeatFilm.Ground(image: nil, rect: rect)
        lines = some.map { run in Path { p in for piece in ground.place(run) { p.addLines(piece) } } }
    }

    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / Film.size.width, y: size.width / Film.size.width)
            func layer(_ color: RGBA, _ opacity: Double, _ width: Double) {
                for l in lines { g.stroke(l, with: .color(Color(color.ui).opacity(opacity)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)) }
            }
            layer(theme.ramp[1], 0.12, 26); layer(theme.ramp[2], 0.5, 10); layer(theme.ramp[4], 0.16, 7)
        }
        .accessibilityElement().accessibilityLabel("Preview in the \(theme.name) theme")
    }
}

/// City names for areas. Asks Apple about a spot rounded to about a kilometer, never an exact place.
@MainActor private enum Places {
    private static var known: [String: String] = [:]

    static func name(_ runs: [HeatRun]) async -> String? {
        let m = HeatMath.middle(runs.map { HeatMath.middle($0.pieces.flatMap { $0 }) })
        let lat = (m.lat * 100).rounded() / 100, lon = (m.lon * 100).rounded() / 100, key = "\(lat),\(lon)"
        if let name = known[key] { return name }
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon)).first else { return nil }
        let name = p.locality ?? p.subAdministrativeArea ?? p.administrativeArea
        if let name { known[key] = name }
        return name
    }
}

private struct Player: UIViewRepresentable {
    let player: AVPlayer
    final class Screen: UIView { override static var layerClass: AnyClass { AVPlayerLayer.self } }
    func makeUIView(context: Context) -> Screen { let v = Screen(); (v.layer as? AVPlayerLayer)?.player = player; return v }
    func updateUIView(_ v: Screen, context: Context) { (v.layer as? AVPlayerLayer)?.player = player }
}
