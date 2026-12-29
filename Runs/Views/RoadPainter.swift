import MapKit
import SwiftUI

/// Paint over the roads that should never be drawn. Your runs are on the map, and what's left of them updates as you paint.
struct RoadPainter: View {
    let runs: [RunSummary]
    @Environment(HealthStore.self) private var health
    @Environment(PrivacySettings.self) private var privacy
    @Environment(\.dismiss) private var dismiss

    fileprivate enum Tool: Hashable { case paint, erase, move }
    fileprivate struct Track { var points: [TrackPoint]; var seed: Int; var isSample: Bool }
    /// What the map draws. `version` goes up with every change.
    fileprivate struct Lines { var version = 0; var all: [[CLLocationCoordinate2D]] = []; var shown: [[CLLocationCoordinate2D]] = [] }
    private struct Work: Equatable { var hidden: Hidden; var loaded: Int }

    @State private var tool = Tool.paint
    @State private var hidden: Hidden
    @State private var history: [Hidden] = []
    @State private var tracks: [Track] = []
    @State private var lines = Lines()
    @State private var center: CLLocationCoordinate2D?
    @State private var reading = true
    private let start: Hidden

    init(runs: [RunSummary], start: Hidden) { self.runs = runs; self.start = start; _hidden = State(initialValue: start) }

    var body: some View {
        NavigationStack {
            PaintMap(tool: tool, hidden: hidden, lines: lines, center: center) { road in step { $0.roads.append(road) } } erase: { gone in step { $0.roads.removeAll(where: gone) } }
                .ignoresSafeArea(edges: .horizontal)
                .overlay { if reading && tracks.isEmpty { ProgressView("Reading your runs").padding(20).background(.regularMaterial, in: .rect(cornerRadius: 14)) } }
                .safeAreaInset(edge: .bottom, spacing: 0) { controls }
                .navigationTitle("Roads to hide").navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Undo", systemImage: "arrow.uturn.backward") { if let last = history.popLast() { hidden = last } }.disabled(history.isEmpty)
                        Button("Done") { privacy.change { $0.roads = hidden.roads; $0.home = hidden.home }; dismiss() }.fontWeight(.semibold)
                    }
                }
        }
        .tint(.primary)
        .sensoryFeedback(.impact(weight: .light), trigger: hidden)
        .task { await load() }
        .task(id: Work(hidden: hidden, loaded: tracks.count)) { await redraw() }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Choice(nil, $tool, [(.paint, Text("Paint")), (.erase, Text("Erase")), (.move, Text("Move map"))])
            // Always the same height, so the map doesn't move under your finger.
            Text(hint).font(.footnote).lineLimit(2, reservesSpace: true)
            if hidden.home != nil {
                Button("Remove the home circle") { step { $0.home = nil } }.font(.footnote.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private var hint: String {
        switch tool {
        case .paint: "Drag along a road to hide it. Pinch to zoom in for a finer brush."
        case .erase: "Tap paint to remove it."
        case .move: "Drag to move the map."
        }
    }

    private func step(_ edit: (inout Hidden) -> Void) {
        var new = hidden
        edit(&new)
        if new != hidden { history.append(hidden); hidden = new }
    }

    private func load() async {
        var found: [Track] = []
        for run in runs.prefix(400) {
            if Task.isCancelled { return }
            guard let d = try? await health.detail(for: run, remember: false), d.points.count > 1 else { continue }
            var thin: [TrackPoint] = []
            for p in d.points where thin.last.map({ RunMath.meters($0, p) >= 8 }) ?? true { thin.append(p) }
            // Always keep the real finish.
            if let last = d.points.last, thin.last != last { thin.append(last) }
            found.append(Track(points: thin, seed: d.seed, isSample: d.isSample))
            // Show the newest right away, the rest in batches.
            if found.count == 20 || found.count % 100 == 0 { show(found) }
        }
        show(found)
        reading = false
    }

    private func show(_ found: [Track]) {
        if center == nil, !found.isEmpty {
            // Opens where you start most often, or at the place already hidden.
            let ends = found.flatMap { [$0.points[0], $0.points[$0.points.count - 1]] }
            let busiest = ends.max { a, b in ends.filter { RunMath.meters(a, $0) < 100 }.count < ends.filter { RunMath.meters(b, $0) < 100 }.count }
            if let r = start.roads.first, let lat = r.lats.first, let lon = r.lons.first { center = .init(latitude: lat, longitude: lon) }
            else if let home = start.home { center = .init(latitude: home.lat, longitude: home.lon) }
            else if let busiest { center = .init(latitude: busiest.lat, longitude: busiest.lon) }
        }
        tracks = found
    }

    private func redraw() async {
        let tracks = tracks, hidden = hidden
        let made = await Task.detached(priority: .userInitiated) {
            func line(_ p: [TrackPoint]) -> [CLLocationCoordinate2D] { p.map { .init(latitude: $0.lat, longitude: $0.lon) } }
            return (tracks.map { line($0.points) }, tracks.flatMap { hidden.visible($0.points, seed: $0.seed, trims: !$0.isSample).map(line) })
        }.value
        if !Task.isCancelled { lines = Lines(version: lines.version + 1, all: made.0, shown: made.1) }
    }
}

// MARK: Map

/// Everything hidden, drawn at its true width on the ground.
private final class Paint: NSObject, MKOverlay {
    let hidden: Hidden
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world
    init(_ hidden: Hidden) { self.hidden = hidden }
}

private final class PaintRenderer: MKOverlayRenderer {
    override func draw(_ rect: MKMapRect, zoomScale: MKZoomScale, in g: CGContext) {
        guard let hidden = (overlay as? Paint)?.hidden else { return }
        // One layer, so crossing strokes don't get darker.
        g.setAlpha(0.45); g.beginTransparencyLayer(auxiliaryInfo: nil)
        g.setStrokeColor(UIColor.systemRed.cgColor); g.setFillColor(UIColor.systemRed.cgColor); g.setLineCap(.round); g.setLineJoin(.round)
        for road in hidden.roads {
            guard let lat = road.lats.first else { continue }
            let wide = road.radius * 2 * MKMapPointsPerMeterAtLatitude(lat)
            let path = CGMutablePath(), dots = zip(road.lats, road.lons).map { point(for: MKMapPoint(.init(latitude: $0, longitude: $1))) }
            path.addLines(between: dots.count == 1 ? [dots[0], dots[0]] : dots)
            guard path.boundingBox.insetBy(dx: -wide, dy: -wide).intersects(self.rect(for: rect)) else { continue }
            g.addPath(path); g.setLineWidth(wide); g.strokePath()
        }
        if let home = hidden.home {
            let c = point(for: MKMapPoint(.init(latitude: home.lat, longitude: home.lon))), r = home.radius * MKMapPointsPerMeterAtLatitude(home.lat)
            g.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
        g.endTransparencyLayer()
    }
}

private struct PaintMap: UIViewRepresentable {
    let tool: RoadPainter.Tool
    let hidden: Hidden
    let lines: RoadPainter.Lines
    let center: CLLocationCoordinate2D?
    let add: (HiddenRoad) -> Void
    /// Removes the roads the closure picks.
    let erase: ((HiddenRoad) -> Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(), c = context.coordinator
        let look = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted); look.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = look
        map.isPitchEnabled = false; map.isRotateEnabled = false
        map.delegate = c
        c.brush.fillColor = nil; c.brush.strokeColor = UIColor.systemRed.withAlphaComponent(0.45).cgColor
        c.brush.lineCap = .round; c.brush.lineJoin = .round; c.brush.lineWidth = Coordinator.width
        map.layer.addSublayer(c.brush)
        let drag = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.drag)), tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap))
        drag.maximumNumberOfTouches = 1; drag.delegate = c
        c.dragging = drag
        map.addGestureRecognizer(drag); map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        // One finger paints, two still zoom.
        map.isScrollEnabled = tool == .move
        c.dragging?.isEnabled = tool != .move
        if let center, !c.placed {
            c.placed = true
            map.setRegion(MKCoordinateRegion(center: center, latitudinalMeters: 700, longitudinalMeters: 700), animated: false)
        }
        if c.version != lines.version {
            c.version = lines.version
            let new = [lines.all, lines.shown].map { MKMultiPolyline($0.map { MKPolyline(coordinates: $0, count: $0.count) }) }
            map.removeOverlays(c.routes)
            c.routes = new; c.shown = new[1]
            map.insertOverlay(new[0], at: 0, level: .aboveRoads); map.insertOverlay(new[1], at: 1, level: .aboveRoads)
        }
        if c.paint?.hidden != hidden {
            let new = Paint(hidden)
            if let old = c.paint { map.removeOverlay(old) }
            c.paint = new
            map.addOverlay(new, level: .aboveLabels)
        }
    }

    @MainActor final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        /// The brush on screen, in points.
        static let width = 26.0
        var parent: PaintMap?
        var placed = false, version = 0
        var routes: [MKMultiPolyline] = [], shown: MKMultiPolyline?, paint: Paint?
        weak var dragging: UIPanGestureRecognizer?
        let brush = CAShapeLayer()
        private var trail: [CGPoint] = [], down = CGPoint.zero

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if touch.phase == .began { down = touch.location(in: g.view) }
            return true
        }

        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let paint = overlay as? Paint { return PaintRenderer(overlay: paint) }
            guard let line = overlay as? MKMultiPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKMultiPolylineRenderer(multiPolyline: line)
            r.lineCap = .round; r.lineJoin = .round
            // What still shows is solid. What's hidden stays faintly visible here, so you can see where you ran.
            r.strokeColor = line === shown ? .label : UIColor.label.withAlphaComponent(0.22)
            r.lineWidth = line === shown ? 3.5 : 2
            return r
        }

        @objc func drag(_ g: UIPanGestureRecognizer) {
            guard let map = g.view as? MKMapView, let parent else { return }
            let p = g.location(in: map)
            if parent.tool == .erase { if g.state == .began || g.state == .changed { rub(p, map) }; return }
            switch g.state {
            case .began:
                // The finger has already moved a little by now, so start where it touched down.
                trail = [down, p]
            case .changed: if let last = trail.last, hypot(p.x - last.x, p.y - last.y) >= 5 { trail.append(p) }
            case .ended: if trail.last != p { trail.append(p) }; finish(map)
            default: trail = []
            }
            let path = CGMutablePath(); path.addLines(between: trail)
            CATransaction.begin(); CATransaction.setDisableActions(true); brush.path = path; CATransaction.commit()
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MKMapView, let parent else { return }
            if parent.tool == .erase { rub(g.location(in: map), map) } else if parent.tool == .paint { trail = [g.location(in: map)]; finish(map) }
        }

        private func finish(_ map: MKMapView) {
            defer { trail = [] }
            guard !trail.isEmpty else { return }
            let places = trail.map { map.convert($0, toCoordinateFrom: map) }
            // At least 12 m to each side, because GPS wanders that much between runs.
            parent?.add(HiddenRoad(lats: places.map(\.latitude), lons: places.map(\.longitude), radius: max(12, Self.width / 2 * scale(map))))
        }

        private func rub(_ p: CGPoint, _ map: MKMapView) {
            let c = map.convert(p, toCoordinateFrom: map), spot = TrackPoint(lat: c.latitude, lon: c.longitude, altitude: 0, time: 0), reach = 8 * scale(map)
            parent?.erase { $0.distance(spot) < $0.radius + reach }
        }

        /// Meters per point on screen.
        private func scale(_ map: MKMapView) -> Double {
            map.visibleMapRect.width / max(1, map.bounds.width) / MKMapPointsPerMeterAtLatitude(map.centerCoordinate.latitude)
        }
    }
}
