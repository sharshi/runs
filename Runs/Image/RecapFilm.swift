import UIKit

/// A month or a year in one calm film. On one plain background, each run draws itself and glides into its place on a page.
/// In a year, each month's runs do that together.
struct RecapFilm: Sendable {
    /// One run's line, in any units, thinned out for speed.
    private struct Shape: Sendable {
        var fine, coarse: [[CGPoint]]
        var box: CGRect

        init(_ run: HeatRun) {
            var lines = run.art
            if let first = run.pieces.first?.first {
                let across = cos(first.lat * .pi / 180)
                lines = run.pieces.map { $0.map { CGPoint(x: ($0.lon - first.lon) * across, y: first.lat - $0.lat) } }
            }
            fine = Self.thin(lines, 220); coarse = Self.thin(lines, 60)
            let all = lines.joined(), x = all.map(\.x), y = all.map(\.y)
            let a = CGPoint(x: x.min() ?? 0, y: y.min() ?? 0)
            box = CGRect(x: a.x, y: a.y, width: (x.max() ?? 0) - a.x, height: (y.max() ?? 0) - a.y)
        }
        private static func thin(_ lines: [[CGPoint]], _ most: Int) -> [[CGPoint]] {
            let by = max(1, lines.reduce(0) { $0 + $1.count } / most)
            return by == 1 ? lines : lines.map { l in l.enumerated().filter { $0.offset % by == 0 || $0.offset == l.count - 1 }.map(\.element) }
        }
    }
    /// What draws at the same time: one run in a month's film, one month in a year's.
    private struct Group: Sendable { var label: String; var shapes: [Shape]; var meters: Double; var runs: Int }

    private let title: String
    private let facts: (String, String)
    private let groups: [Group]
    private let wholeYear: Bool
    private let metric: Bool
    let theme: HeatTheme

    /// `runs` are oldest first.
    init(runs: [HeatRun], title: String, wholeYear: Bool, facts: (String, String), metric: Bool, theme: HeatTheme) {
        self.title = title; self.facts = facts; self.wholeYear = wholeYear; self.metric = metric; self.theme = theme
        let calendar = Calendar.current
        if wholeYear {
            let months = Dictionary(grouping: runs) { calendar.component(.month, from: $0.date) }
            groups = months.keys.sorted().map { m in
                let mine = months[m] ?? []
                return Group(label: calendar.standaloneMonthSymbols[m - 1], shapes: mine.map(Shape.init), meters: mine.reduce(0) { $0 + $1.meters }, runs: mine.count)
            }
        } else {
            let day = DateFormatter(); day.setLocalizedDateFormatFromTemplate("MMMd")
            groups = runs.map { Group(label: day.string(from: $0.date), shapes: [Shape($0)], meters: $0.meters, runs: 1) }
        }
    }

    // MARK: Timing

    private var intro: Double { 1.6 }
    private var step: Double { wholeYear ? 1.6 : RecapMath.step(groups.count) }
    private var glide: Double { min(0.8, step * 0.7) }
    /// How much of a group has been drawn. It waits a moment, so the one before is out of the way.
    private func progress(_ s: Double) -> Double { (s / step - 0.25) / 0.7 }

    /// Routes that have come to rest, drawn once and reused. A year can have hundreds.
    private final class Resting {
        var count = 0, onPage = false, image: CGImage?
        private(set) lazy var g: CGContext = {
            let g = Film.context(Int(Film.size.width), Int(Film.size.height))
            g.translateBy(x: 0, y: Film.size.height); g.scaleBy(x: 1, y: -1)
            return g
        }()
    }
    private var done: Double { intro + step * Double(groups.count) + glide }
    private var length: Double { done + 5 }

    /// Plays at normal speed through `show` while it's being saved. Returns the finished video.
    func make(show: @escaping @MainActor (CGImage) -> Void) async throws -> URL {
        let work = Task.detached(priority: .userInitiated) {
            let resting = Resting()
            return try await Film.record(title.replacingOccurrences(of: "/", with: "-") + " recap", frames: Int(length * Film.fps), show: show) { g, t in draw(g, t, resting) }
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// The finished page, to try themes on.
    func preview() -> CGImage? {
        let g = Film.context(Int(Film.size.width), Int(Film.size.height))
        g.translateBy(x: 0, y: Film.size.height); g.scaleBy(x: 1, y: -1)
        draw(g, length, Resting(), ending: false)
        return g.makeImage()
    }

    // MARK: Drawing

    private static let stage = CGRect(x: 130, y: 500, width: 820, height: 800)
    private static let shelf = CGRect(x: 92, y: 1410, width: 896, height: 320)
    private static let page = CGRect(x: 92, y: 500, width: 896, height: 1080)

    private func cell(_ n: Int, of count: Int, in area: CGRect, gap: Double) -> CGRect {
        let c = RecapMath.columns(count, width: area.width, height: area.height), r = (count + c - 1) / c
        // Few runs shouldn't be stretched far apart, and rows start at the top.
        let w = area.width / Double(c), h = min(area.height / Double(r), w * 1.35)
        return CGRect(x: area.minX + Double(n % c) * w, y: area.minY + Double(n / c) * h, width: w, height: h).insetBy(dx: w * gap, dy: h * gap)
    }
    private func onPage(_ n: Int) -> CGRect {
        guard wholeYear else { return cell(n, of: groups.count, in: Self.page, gap: 0.09) }
        var r = cell(n, of: groups.count, in: Self.page, gap: 0.05)
        // Room for the month's name.
        r.origin.y += 52; r.size.height -= 52
        return r
    }
    private func mix(_ a: CGRect, _ b: CGRect, _ t: Double) -> CGRect {
        CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t, width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
    }

    /// The theme's colors, drifting slowly from the first run to the last.
    private func tone(_ n: Int) -> RGBA {
        let x = 1.2 + 2.8 * Double(n) / Double(max(1, groups.count - 1)), i = min(3, Int(x)), f = x - Double(i), a = theme.ramp[i], b = theme.ramp[i + 1]
        return RGBA(a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f)
    }

    private func draw(_ g: CGContext, _ t: Double, _ resting: Resting, ending: Bool = true) {
        g.setFillColor(theme.ground.ui.cgColor); g.fill(Film.full)
        // The title starts in the middle and settles at the top.
        let up = Film.ease((t - 1) / 0.8)
        Film.text(g, title, x: 90, y: 1000 - 830 * up, 230 - 146 * up, .heavy, theme.ink, Film.ease(t / 0.5))

        let unit = metric ? 1000 : 1609.344
        let sum = groups.indices.reduce(0.0) { $0 + groups[$1].meters * Film.ease(progress(t - intro - step * Double($1))) }
        let shown = Film.ease((t - 1.5) / 0.5), number = Film.text(g, Int((sum / unit).rounded()).formatted(), x: 84, y: 384, 230, .heavy, theme.ink, shown, room: 560)
        Film.text(g, metric ? "km" : "miles", x: 104 + number, y: 384, 84, .heavy, theme.ink, shown)

        let open = Film.ease((t - done - 0.1) / 1.1)
        let landed = groups.indices.prefix { t - intro - step * Double($0) >= step + glide }.count
        if open == 0 || open == 1 {
            if open == 1, !resting.onPage { resting.onPage = true; resting.count = 0; resting.g.clear(Film.full) }
            if resting.count < landed || resting.image == nil {
                for n in resting.count..<max(resting.count, landed) {
                    draw(resting.g, groups[n], in: open == 1 ? onPage(n) : cell(n, of: groups.count, in: Self.shelf, gap: 0.08), tone(n), 1)
                }
                resting.count = landed; resting.image = resting.g.makeImage()
            }
            Film.put(g, resting.image, Film.full)
        }
        for n in groups.indices {
            let s = t - intro - step * Double(n)
            if s <= 0 { break }
            let small = cell(n, of: groups.count, in: Self.shelf, gap: 0.08), color = tone(n)
            let box = open > 0 ? mix(small, onPage(n), open) : mix(Self.stage, small, Film.ease((s - step) / glide))
            if n >= landed || (open > 0 && open < 1) { draw(g, groups[n], in: box, color, progress(s)) }
            // Its date fades in with it and out as it leaves. Beside the title, clear of a long distance.
            Film.text(g, groups[n].label, x: 988, y: 170, 84, .heavy, color, min(Film.ease(s / 0.2), 1 - Film.ease((s - step + 0.15) / 0.2)), right: true)
            if wholeYear, open > 0 {
                let r = onPage(n)
                Film.text(g, groups[n].label, x: r.minX, y: r.minY - 16, 38, .semibold, theme.label, Film.ease((t - done - 0.8) / 0.5), room: r.width)
            }
        }
        if ending {
            Film.text(g, facts.0, x: 92, y: 1690, 70, .bold, theme.ink, Film.ease((t - done - 1.1) / 0.6))
            Film.text(g, facts.1, x: 92, y: 1772, 56, .semibold, theme.label, Film.ease((t - done - 1.5) / 0.6))
        }
    }

    /// `d` runs from 0 to 1 while the group draws itself. Several runs start one after another.
    private func draw(_ g: CGContext, _ group: Group, in box: CGRect, _ color: RGBA, _ d: Double) {
        let count = group.shapes.count
        // Arranged for the stage and kept that way, so nothing swaps places as it moves.
        let columns = RecapMath.columns(count, width: Self.stage.width, height: Self.stage.height), rows = (count + columns - 1) / columns
        let w = box.width / Double(columns), h = box.height / Double(rows), side = min(w, h), inset = count > 1 ? 0.11 : 0
        let width = 0.28 * pow(side, 0.62)
        for (i, shape) in group.shapes.enumerated() {
            let wait = count > 1 ? Double(i) / Double(count - 1) * 0.55 : 0, part = Film.ease((d - wait) / (count > 1 ? 0.45 : 1))
            if part <= 0 { break }
            let cell = CGRect(x: box.minX + Double(i % columns) * w, y: box.minY + Double(i / columns) * h, width: w, height: h).insetBy(dx: w * inset, dy: h * inset)
            let k = min(cell.width / max(shape.box.width, 1e-9), cell.height / max(shape.box.height, 1e-9))
            let line = HeatMath.partial(side < 220 ? shape.coarse : shape.fine, part).map { $0.map { CGPoint(x: cell.midX + ($0.x - shape.box.midX) * k, y: cell.midY + ($0.y - shape.box.midY) * k) } }
            if width > 4 { for (more, a) in [(3.0, 0.08), (2, 0.14)] { Film.stroke(g, line, color, width * more, a) } }
            Film.stroke(g, line, color, width, 1)
        }
    }
}
