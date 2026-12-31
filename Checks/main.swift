import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Checks the parts that don't need an iPhone. Run from the repo root; see CLAUDE.md.

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAILED: \(what)") } }

struct Sample: Decodable { var name: String; var points: [[Double]] }
let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: URL(fileURLWithPath: "Runs/Resources/SampleRuns.json")))

/// Lays a drawing out and makes sure no line crosses a number.
func layOut(_ lines: [[CGPoint]], _ format: ImageFormat, stats: Int, options: LayoutOptions, _ name: String) {
    var layout: ImageLayout?
    for shrink in [1, 0.88, 0.76, 0.64, 0.52] {
        let k = shrink * format.typeScale
        let boxes = (0..<stats).map { StatBox(id: "\($0)", size: $0 == 0 ? CGSize(width: 480 * k, height: 200 * k) : CGSize(width: 230 * k, height: 120 * k)) }
        layout = LayoutEngine.solve(route: lines, lead: boxes.first, rest: Array(boxes.dropFirst()), options: options)
        if layout != nil { break }
    }
    guard let layout else { check(false, "no room: \(name)"); return }
    check(layout.stats.count == stats, "missing stat: \(name)")
    let drawn = lines.flatMap { LayoutEngine.walk($0.map(layout.place), every: 3) }
    check(!layout.stats.contains { s in drawn.contains { s.rect.contains($0) } }, "line crosses a stat: \(name)")
    let canvas = CGRect(origin: .zero, size: options.canvas)
    if let logo = options.logo {
        check(!drawn.contains(where: logo.contains), "route covers the Maps logo: \(name)")
        check(!layout.stats.contains { $0.rect.intersects(logo) }, "stat covers the Maps logo: \(name)")
        check(!(layout.border.pieces ?? [layout.border.outline]).joined().contains(where: logo.contains), "border crosses the Maps logo: \(name)")
    }
    check(drawn.allSatisfy(canvas.contains) && layout.stats.allSatisfy { canvas.contains($0.rect) }, "outside the image: \(name)")
}

// Routes, whole and split in two as the home area does.
for s in samples {
    let flat = s.points.map { CGPoint(x: $0[1] * 0.5 * 111_320, y: -$0[0] * 111_320) }, cut = flat.count / 2
    for f in ImageFormat.allCases { for n in [1, 4, 7] {
        var style = ImageStyle(); style.format = f
        let o = style.layoutOptions
        layOut([flat], f, stats: n, options: o, "\(s.name) \(f) \(n)")
        layOut([Array(flat[..<(cut - 1)]), Array(flat[(cut + 1)...])], f, stats: n, options: o, "\(s.name) split \(f) \(n)")
    } }
}

// Runs with no route.
let heart = (0..<300).map { HeartSample(time: Double($0) * 6, bpm: 140 + 15 * sin(Double($0) / 20)) }
for f in ImageFormat.allCases { for shape in IndoorShape.allCases { for miles in [0.0, 0.4, 3.2, 13.1] {
    var n = RunNumbers(); n.meters = miles * 1609.344; n.seconds = 1800
    let art = IndoorArt.make(shape, numbers: n, heart: heart, format: f, metric: false)
    var plain = ImageStyle(); plain.map = .none; plain.format = f
    let o = plain.layoutOptions
    layOut(art.lines + art.guide, f, stats: 4, options: o, "\(shape) \(miles) mi \(f)")
} } }

// Shuffled looks repeat for the same seed and stay readable.
for i in 0..<2000 {
    var a = SeededGenerator(i), b = SeededGenerator(i)
    let s = ImageStyle().shuffled(using: &a)
    check(s == ImageStyle().shuffled(using: &b), "shuffle \(i) isn't repeatable")
    check(s.ink.contrast(s.ground) >= 4.5 && s.labelInk.contrast(s.ground) >= 4.5 && s.routeColor.contrast(s.ground) >= 3, "shuffle \(i) is hard to read")
}

// The app's controls stay readable on any background, and recoloring is told apart from a new layout.
for i in 0..<512 {
    var s = ImageStyle(); s.ground = RGBA(Double(i % 8) / 7, Double(i / 8 % 8) / 7, Double(i / 64) / 7)
    check(s.onGround.contrast(s.ground) >= 4.5, "controls are hard to read on background \(i)")
}
var recolored = ImageStyle(); recolored.ground = RGBA(hex: 0x123456); recolored.glow = 1
var moved = ImageStyle(); moved.padding += 1
let boxed = ImageStyle.decode(Data(#"{"name":"Mine","backing":"glass"}"#.utf8))
check(boxed?.name == "Mine" && boxed?.backing == .outline, "old glass looks load with the outline")
check(recolored.onlyRecolors(ImageStyle()) && !moved.onlyRecolors(ImageStyle()), "recolor check")

// Saved looks survive a round trip, and older ones pick up new defaults.
for s in ImageStyle.starters { check(ImageStyle.decode(try JSONEncoder().encode(s)) == s, "look \(s.name) changed when saved") }
check(ImageStyle.decode(Data(#"{"name":"Old"}"#.utf8))?.stats == ImageStyle().stats, "old look didn't load")

// Hills, drift and privacy, on an invented run.
func run(climbing grade: Double) -> [TrackPoint] { (0...1200).map { TrackPoint(lat: 60 + Double($0) * 3 / 111_195, lon: 24, altitude: Double($0) * 3 * grade, time: Double($0)) } }
let flatRun = run(climbing: 0), hill = run(climbing: 0.05)
let flatGap = RunMath.gradeAdjusted(flatRun, seconds: 1200, meters: 3600) ?? 0, hillGap = RunMath.gradeAdjusted(hill, seconds: 1200, meters: 3600) ?? 0
check(abs(flatGap - 1.0 / 3) < 0.001, "flat pace should be unchanged")
check(hillGap < flatGap * 0.85, "uphill should count as faster")
let rising = (0...1200).map { HeartSample(time: Double($0), bpm: $0 < 600 ? 150 : 165) }
check(abs((RunMath.drift(flatRun, heart: rising) ?? 0) - 9.09) < 0.2, "drift")
let home = HomeZone.around(lat: flatRun[0].lat, lon: flatRun[0].lon, radius: 250)
check(home.contains(flatRun[0]), "home should be inside its circle")
let shown = Hidden(home: home).visible(flatRun, seed: 5).flatMap { $0 }
check(!shown.isEmpty && !shown.contains(where: home.contains), "home area is visible")
check(shown.first != flatRun.first && shown.last != flatRun.last, "start or finish is visible")

// Painted roads. The run goes straight north for 3.6 km; paint is 20 m to each side.
func paint(_ from: Double, _ to: Double) -> HiddenRoad { HiddenRoad(lats: [60 + from / 111_195, 60 + to / 111_195], lons: [24, 24], radius: 20) }
func spans(_ h: Hidden, _ pts: [TrackPoint] = flatRun) -> [ClosedRange<Double>] { h.visible(pts, seed: 5).map { RunMath.meters(flatRun[0], $0[0])...RunMath.meters(flatRun[0], $0.last!) } }
func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 7 }
let atHome = spans(Hidden(roads: [paint(0, 200)]))
check(atHome.count == 1 && close(atHome[0].lowerBound, 220) && atHome[0].upperBound < 3500, "a painted start is cut where the paint ends, the other end as usual: \(atHome)")
let middle = spans(Hidden(roads: [paint(1000, 1300)], ends: false))
check(middle.count == 2 && close(middle[0].upperBound, 980) && close(middle[1].lowerBound, 1320) && middle[0].lowerBound == 0, "a painted middle: \(middle)")
let sparse = [flatRun[0], flatRun[1200]]
check(spans(Hidden(roads: [paint(1000, 1300)], ends: false), sparse).count == 2, "a line can't jump across paint")
check(spans(Hidden(roads: [paint(1000, 1300), paint(1370, 1500)], ends: false)).count == 2, "crumbs are dropped")
var away = paint(0, 3600); away.lons = [24.01, 24.01]
check(Hidden(roads: [away], ends: false).visible(flatRun, seed: 5) == [flatRun], "paint elsewhere changes nothing")
let kept = Hidden(home: home, roads: [paint(0, 200)])
check((try? JSONDecoder().decode(Hidden.self, from: JSONEncoder().encode(kept))) == kept, "hidden places changed when saved")

// The heat map: areas, the usual route, timing, and what stays hidden.
typealias Spot = HeatMath.Spot
let cities = [Spot(lat: 60.17, lon: 24.94), Spot(lat: 60.18, lon: 24.93), Spot(lat: 61.5, lon: 23.76), Spot(lat: 60.2, lon: 24.95)]
check(HeatMath.areas(cities) == [[0, 1, 3], [2]], "areas")
func street(_ from: Double, _ to: Double, east: Double, shift: Double = 0) -> [Spot] { stride(from: from, to: to, by: 15).map { Spot(lat: 60 + $0 / 111_320, lon: 24 + (east + shift) / 55_660) } }
let trips = [street(0, 5000, east: 0), Array(street(0, 5000, east: 0, shift: 12).reversed()), street(0, 3200, east: 0, shift: -9), street(0, 5000, east: 2000), street(0, 1000, east: 0), street(0, 5000, east: 4000)]
let usual = HeatMath.usual(trips)
check(usual?.runs == [0, 1, 2], "usual route \(String(describing: usual))")
check(HeatMath.usual(Array(trips[2...])) == nil, "a route run once isn't usual")
for n in [1, 5, 16, 54, 365, 900] {
    let s = HeatMath.schedule(n)
    check(s.beats.count == n && s.end <= 17.5 && zip(s.beats, s.beats.dropFirst()).allSatisfy { $0.start < $1.start }, "schedule for \(n) runs takes \(s.end)")
}
let two = [[CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)], [CGPoint(x: 5, y: 0), CGPoint(x: 6, y: 0)]]
check(HeatMath.partial(two, 1) == two && HeatMath.partial(two, 0.75).last?.last == CGPoint(x: 5.5, y: 0) && HeatMath.partial(two, 0).isEmpty, "partial route")
for i in 0..<200 {
    // A front door anywhere, with GPS that's off by up to 40 m.
    let door = Spot(lat: 40.3 + Double(i) * 0.137, lon: -70 + Double(i) * 0.611)
    let ends = (0..<8).map { k in Spot(lat: door.lat + 40 * sin(Double(k)) / 111_320, lon: door.lon + 40 * cos(Double(k)) / (111_320 * cos(door.lat * .pi / 180))) }
    let zones = Privacy.busyEnds(ends)
    check(zones.count == 1 && zones.allSatisfy { z in (ends + [door]).allSatisfy { z.contains(TrackPoint(lat: $0.lat, lon: $0.lon, altitude: 0, time: 0)) } }, "front door \(i) isn't covered")
}
let scattered = (0..<400).map { Spot(lat: 60.17 + Double($0 % 20) * 0.0015, lon: 24.9 + Double($0 / 20) * 0.003) }
let cabin = Array(repeating: Spot(lat: 61.5, lon: 23.76), count: 4), flat = Array(repeating: Spot(lat: 60.2, lon: 24.8), count: 90)
let covered = Privacy.busyEnds(scattered + cabin + flat)
check(covered.contains { $0.contains(TrackPoint(lat: 61.5, lon: 23.76, altitude: 0, time: 0)) } && covered.contains { $0.contains(TrackPoint(lat: 60.2, lon: 24.8, altitude: 0, time: 0)) }, "a second home isn't covered")
check(covered.count == 2, "scattered finishes shouldn't be hidden: \(covered.count) places")
check(Privacy.busyEnds([cities[0], cities[0]]).isEmpty, "two runs don't make a busy place")

// Recaps.
check(RecapMath.columns(16, width: 896, height: 320) == 8 && RecapMath.columns(1, width: 10, height: 1) == 1 && RecapMath.columns(12, width: 896, height: 1080) == 3, "recap columns")
check([1, 5, 16, 31, 62, 100].allSatisfy { let s = RecapMath.step($0); return s > 0.12 && s * Double($0) <= 17.5 }, "recap pace")
let entries = [RecapMath.Entry(month: 6, meters: 8046.72, seconds: 2700), .init(month: 7, meters: 16093.44, seconds: 5400), .init(month: 7, meters: 1609.344, seconds: 600)]
func facts(_ year: Bool, _ finished: Bool, _ before: Double, metric: Bool = false) -> (String, String) { RecapMath.facts(entries, wholeYear: year, finished: finished, before: ("May", before), metric: metric) { "month \($0)" } }
check(facts(false, true, 8046.72) == ("3 runs, longest 10.00 mi", "11 miles more than May"), "recap comparison \(facts(false, true, 8046.72))")
check(facts(false, false, 8046.72).1 == "2 h 25 min of running" && facts(false, true, 90000).1 == "2 h 25 min of running" && facts(false, true, 0).1 == "2 h 25 min of running", "no comparison when it isn't over, isn't more, or there's nothing before")
check(facts(true, false, 0, metric: true) == ("3 runs, longest 16.09 km", "Most in month 7, 18 km"), "best month")

// The treadmill sensor. The bytes are the ones the firmware's tests expect.
let status = TreadmillStatus(Data([1, 3, 7, 0, 0x59, 2, 0, 0, 0xD0, 0x07, 0x54, 0xEC, 0, 0, 0xF4, 1, 0, 0, 60, 0]))
check(status?.moving == true && status?.active == true && status?.simulated == false && status?.session == 7 && status?.revolutions == 601, "treadmill status")
check(status?.circumference == 0.2 && status?.elapsed == 60.5 && status?.idle == 0.5 && status?.movingSeconds == 60, "treadmill status times")
check(TreadmillStatus(Data([2, 0])) == nil, "short status")
check(status?.profile == .treadmill && status?.sleepMinutes == 0, "a treadmill unit stays awake")
var rowing: [UInt8] = [1, 0x70]
rowing += [UInt8](repeating: 0, count: 18)
check(TreadmillStatus(Data(rowing))?.profile == .rower && TreadmillStatus(Data(rowing))?.sleepMinutes == 5, "unit profile and sleep")
check(TreadmillCommand.profile(.rower).data == Data([4, 2, 0]) && TreadmillCommand.sleep(minutes: 15).data == Data([5, 15, 0]), "unit commands")
let chunk = TreadmillLogChunk(Data([7, 0, 5, 0, 7, 0, 100, 0, 1, 0]))
check(chunk?.session == 7 && chunk?.from == 5 && chunk?.total == 7 && chunk?.counts == [100, 1], "treadmill log")
check(TreadmillCommand.circumference(meters: 0.16).data == Data([1, 0x40, 0x06]) && TreadmillCommand.log(from: 300).data == Data([3, 44, 1]), "treadmill commands")

let began = Date(timeIntervalSince1970: 1_800_000_000)
let belted = TreadmillRecord(session: 7, start: began, end: began.addingTimeInterval(45), revolutions: 250, circumference: 0.2, movingSeconds: 35, counts: [100, 0, 50, 50, 50])
check(abs(belted.meters - 50) < 1e-9 && abs(belted.pieces.reduce(0) { $0 + $1.meters } - 50) < 1e-9, "treadmill distance")
check(belted.pieces.count == 4 && belted.pieces.last?.end == belted.end, "treadmill pieces")
check(belted.pauses.count == 1 && belted.pauses[0].from == began.addingTimeInterval(10) && belted.pauses[0].to == began.addingTimeInterval(20), "treadmill pause")
check(abs(belted.meters(from: began.addingTimeInterval(5), to: began.addingTimeInterval(25)) - 15) < 1e-9, "distance in a window")
check(TreadmillMath.circumference(meters: 100, pulses: 625) == 0.16 && TreadmillMath.circumference(beltMeters: 2.5, laps: 10, pulses: 125) == 0.2, "calibration")
check(TreadmillMath.circumference(meters: 100, pulses: 3) == nil && TreadmillMath.circumference(meters: 0, pulses: 100) == nil, "too little to calibrate")

func span(_ id: String, _ from: Double, _ to: Double, ours: Bool, indoor: Bool = true) -> TreadmillMath.Workout {
    .init(id: id, start: began.addingTimeInterval(from), end: began.addingTimeInterval(to), ours: ours, indoor: indoor)
}
let both = TreadmillMath.match([span("watch", -5, 50, ours: false), span("mine", 0, 45, ours: true)], [belted])
check(abs((both.meters["watch"] ?? 0) - 50) < 1e-9 && both.hidden == ["mine"], "the Watch's run gets the sensor's distance")
let partly = TreadmillMath.match([span("watch", 0, 25, ours: false), span("mine", 0, 45, ours: true)], [belted])
check(partly.meters["watch"] != nil && partly.hidden.isEmpty, "a Watch workout that stopped early doesn't hide the whole run")
let elsewhere = TreadmillMath.match([span("outside", 0, 45, ours: false, indoor: false), span("long", 0, 600, ours: false)], [belted])
check(elsewhere.meters.isEmpty && elsewhere.hidden.isEmpty, "outdoor and barely covered runs are left alone")
check(TreadmillSaving.unlessRecorded.writes(recorded: false) && !TreadmillSaving.unlessRecorded.writes(recorded: true)
      && TreadmillSaving.always.writes(recorded: true) && !TreadmillSaving.never.writes(recorded: false), "duplicate setting")

// Treadmile on the Watch: its workout is the only one.
var watchRun = span("watch", -5, 50, ours: false); watchRun.exact = true
let one = TreadmillMath.match([watchRun, span("mine", 0, 45, ours: true)], [belted])
check(one.meters.isEmpty && one.hidden == ["mine"], "the Watch's own distance stays, and the phone's copy hides")
check(TreadmillSaving.allCases.allSatisfy { !$0.writes(recorded: true, byTreadmileWatch: true) }, "never a second workout beside Treadmile's")

func said(_ session: Int, _ revolutions: Int, elapsed: Double, moving: Bool = true, pretend: Bool = false) -> TreadmillStatus {
    func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * $0) & 0xFF) } }
    let flags: UInt8 = (moving ? 1 : 0) | 2 | (pretend ? 4 : 0)
    var bytes: [UInt8] = [1, flags]
    for (value, size) in [(session, 2), (revolutions, 4), (2000, 2), (Int(elapsed * 1000), 4), (0, 4), (0, 2)] { bytes += le(value, size) }
    return TreadmillStatus(Data(bytes))!
}
var tally = TreadmillTally()
tally.update(said(3, 10, elapsed: 1), sinceStart: 5)
tally.update(said(3, 60, elapsed: 6), sinceStart: 10)
check(abs(tally.meters - 12) < 1e-9 && abs(tally.speed - 2) < 1e-9 && !tally.startedEarlier, "a new session counts from zero \(tally.meters) \(tally.speed)")
tally.update(said(3, 660, elapsed: 66), sinceStart: 70)
check(abs(tally.meters - 132) < 1e-9, "distance missed while disconnected is picked up")
tally.update(said(3, 660, elapsed: 70, moving: false), sinceStart: 74)
check(tally.speed == 0, "a stopped belt has no speed")
tally.update(said(4, 20, elapsed: 3), sinceStart: 100)
check(abs(tally.meters - 136) < 1e-9, "a restarted sensor adds on")
var late = TreadmillTally()
late.update(said(3, 5000, elapsed: 900), sinceStart: 0)
late.update(said(3, 5010, elapsed: 901, pretend: true), sinceStart: 1)
check(abs(late.meters - 2) < 1e-9 && late.startedEarlier && late.pretend, "an older session only counts from the start of the workout")

var cycling = TreadmillTally()
var onBike: [UInt8] = [1, 0x0B, 1, 0, 200, 0, 0, 0, 0x70, 0x17]
onBike += [UInt8](repeating: 0, count: 10)
cycling.update(TreadmillStatus(Data(onBike))!, sinceStart: 60)
check(cycling.meters == 0 && cycling.session == nil, "a bike unit isn't a run")

// Demo mode: a believable run whose numbers agree with each other, and that never counts as a real one.
let demo = TreadmillDemo.status(at: 125)
check(demo.simulated && demo.active && demo.moving && demo.elapsed == 125, "demo status")
check(TreadmillDemo.counts(at: 125).count == 13 && TreadmillDemo.counts(at: 125).reduce(0, +) == demo.revolutions, "demo log adds up")
check((0..<600).allSatisfy { let v = TreadmillDemo.meters(at: Double($0 + 1)) - TreadmillDemo.meters(at: Double($0)); return v >= 1.5 && v <= 3.3 }, "demo speed")
check(!TreadmillDemo.status(at: 0).active && TreadmillDemo.counts(at: 0).isEmpty, "demo starts empty")
var demoRecord = belted; demoRecord.demo = true
let ignored = TreadmillMath.match([span("watch", -5, 50, ours: false)], [demoRecord])
check(ignored.meters.isEmpty, "a demo run never changes a real workout")
check((try? JSONDecoder().decode(TreadmillRecord.self, from: JSONEncoder().encode(belted)))?.demo == nil, "older records aren't demos")

// The build guide's links are plain until a tag is added.
check(BuildGuide.parts.count == 4 && BuildGuide.parts.allSatisfy { BuildGuide.link($0)?.absoluteString == $0.page }, "plain part links")
let tagged = ["www.amazon.com": URLQueryItem(name: "tag", value: "x-20")]
check(BuildGuide.link(BuildGuide.parts[1], tags: tagged)?.absoluteString == "https://www.amazon.com/dp/B0F32JZWM7?tag=x-20"
      && BuildGuide.link(BuildGuide.parts[3], tags: tagged)?.query?.contains("k=") == true && BuildGuide.link(BuildGuide.parts[3], tags: tagged)?.query?.hasSuffix("tag=x-20") == true
      && BuildGuide.link(BuildGuide.parts[0], tags: tagged)?.absoluteString == BuildGuide.parts[0].page, "tagged part links")

print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
