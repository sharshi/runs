import SwiftUI

// The app has no color of its own. Everything around a card borrows the card's background and is drawn in black or white on top.

struct Chrome: Equatable {
    var ink = Color.primary
    var ground = Color(.systemBackground)
    var scheme = ColorScheme.light

    init() {}
    init(_ s: ImageStyle) {
        ink = Color(s.onGround.ui); ground = Color(s.ground.ui)
        scheme = s.onGround.r > 0.5 ? .dark : .light
    }
    /// Behind a control, and the filled part of one.
    var quiet: Color { ink.opacity(0.08) }
    var filled: Color { ink.opacity(0.18) }
}

private struct ChromeKey: EnvironmentKey { static let defaultValue = Chrome() }
extension EnvironmentValues { var chrome: Chrome { get { self[ChromeKey.self] } set { self[ChromeKey.self] = newValue } } }

extension View {
    /// Glass in the card's color where the system has it, a tinted blur where it doesn't.
    @ViewBuilder func floating(_ chrome: Chrome, in shape: some Shape = .capsule) -> some View {
        if #available(iOS 26, *) { glassEffect(.regular.tint(chrome.ground.opacity(0.7)).interactive(), in: shape) } else { background(chrome.ground.opacity(0.7), in: shape).background(.ultraThinMaterial, in: shape) }
    }
    /// Stops the system from shading the top of the screen, so the card's color runs all the way up.
    @ViewBuilder func plainTopEdge() -> some View {
        if #available(iOS 26, *) { scrollEdgeEffectHidden(true, for: .all) } else { self }
    }
    /// Lets a card grow into the open run and shrink back.
    @ViewBuilder func zoomSource(_ id: String, _ space: Namespace.ID) -> some View {
        if #available(iOS 18, *) { matchedTransitionSource(id: id, in: space) } else { self }
    }
    @ViewBuilder func zoomTarget(_ id: String, _ space: Namespace.ID) -> some View {
        if #available(iOS 18, *) { navigationTransition(.zoom(sourceID: id, in: space)) } else { self }
    }
}

private let corner = 12.0
private let rowHeight = 46.0

/// A slider you can grab anywhere along its row. The fill shows where it's set.
struct Dial: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var show: (Double) -> String
    @Environment(\.chrome) private var chrome
    @State private var start = 0.0

    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double? = nil, show: ((Double) -> String)? = nil) {
        self.title = title; _value = value; self.range = range; self.step = step
        self.show = show ?? { range.upperBound <= 2 ? "\(Int(($0 * 100).rounded()))%" : "\(Int($0.rounded()))" }
    }

    private var part: Double { min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound))) }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(show(value)).monospacedDigit().fontWeight(.semibold)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: rowHeight)
        .background {
            GeometryReader { g in
                chrome.quiet
                chrome.filled.frame(width: g.size.width * part)
            }
        }
        .clipShape(.rect(cornerRadius: corner))
        .overlay {
            SideDrag { start = value } moved: { by in
                var next = min(range.upperBound, max(range.lowerBound, start + by * (range.upperBound - range.lowerBound)))
                if let step { next = min(range.upperBound, range.lowerBound + ((next - range.lowerBound) / step).rounded() * step) }
                if next != value { value = next }
            }
        }
        .accessibilityRepresentation { Slider(value: $value, in: range, step: step ?? (range.upperBound - range.lowerBound) / 20) { Text(title) } }
    }
}

/// Follows sideways drags only, so the tray still scrolls when your finger lands on a dial.
private struct SideDrag: UIViewRepresentable {
    var began: () -> Void
    /// How far the finger has moved, as a share of the row's width.
    var moved: (Double) -> Void

    func makeCoordinator() -> Follower { Follower(self) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView(), pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Follower.pan))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { context.coordinator.drag = self }

    final class Follower: NSObject, UIGestureRecognizerDelegate {
        var drag: SideDrag
        init(_ d: SideDrag) { drag = d }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view, view.bounds.width > 0 else { return }
            if g.state == .began { drag.began() }
            if g.state == .began || g.state == .changed { drag.moved(g.translation(in: view).x / view.bounds.width) }
        }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let v = (g as? UIPanGestureRecognizer)?.velocity(in: g.view) else { return true }
            return abs(v.x) > abs(v.y)
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Put behind a tray. Keeps a drag that misses a dial from being taken as "go back" or "pull down to close".
/// Dials, scrolling and buttons are unaffected.
struct StayOpen: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { Guard() }
    func updateUIView(_ view: UIView, context: Context) {}

    private final class Guard: UIView, UIGestureRecognizerDelegate {
        private lazy var pan: UIPanGestureRecognizer = {
            let p = UIPanGestureRecognizer()
            p.delegate = self; p.cancelsTouchesInView = false
            return p
        }()
        /// Touches land on the controls in front, so it listens from the window.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            pan.view?.removeGestureRecognizer(pan)
            window?.addGestureRecognizer(pan)
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { bounds.contains(touch.location(in: self)) }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !closes(other) }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { closes(other) }
        /// The navigation gestures are pans on a view that holds this whole screen.
        private func closes(_ other: UIGestureRecognizer) -> Bool {
            guard other is UIPanGestureRecognizer, let view = other.view, !(view is UIScrollView) else { return false }
            return isDescendant(of: view)
        }
    }
}

struct Switch: View {
    let title: String
    @Binding var on: Bool
    init(_ title: String, _ on: Binding<Bool>) { self.title = title; _on = on }
    var body: some View { Toggle(title, isOn: $on).toggleStyle(FilledRow()) }
}

private struct FilledRow: ToggleStyle {
    @Environment(\.chrome) private var chrome
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack {
                c.label
                Spacer()
                Image(systemName: c.isOn ? "checkmark.circle.fill" : "circle").font(.title3)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: rowHeight)
            .background(c.isOn ? chrome.filled : chrome.quiet, in: .rect(cornerRadius: corner))
            .contentShape(.rect)
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
    }
}

/// A few options side by side. The chosen one is solid.
struct Choice<T: Hashable>: View {
    var title: String?
    @Binding var value: T
    let options: [(T, Text)]
    @Environment(\.chrome) private var chrome

    init(_ title: String? = nil, _ value: Binding<T>, _ options: [(T, Text)]) { self.title = title; _value = value; self.options = options }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).padding(.horizontal, 14).padding(.top, 6) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options, id: \.0) { option, name in
                        let chosen = option == value
                        Button { value = option } label: {
                            name.lineLimit(1).padding(.horizontal, 14).frame(minHeight: rowHeight)
                                .foregroundStyle(chosen ? chrome.ground : chrome.ink)
                                .background(chosen ? chrome.ink : chrome.quiet, in: .rect(cornerRadius: corner))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            }
            .scrollClipDisabled()
        }
    }
}

struct Swatch: View {
    let title: String
    @Binding var color: RGBA
    @Environment(\.chrome) private var chrome
    init(_ title: String, _ color: Binding<RGBA>) { self.title = title; _color = color }

    var body: some View {
        ColorPicker(title, selection: Binding(get: { Color(color.ui) }, set: { new in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(new).getRed(&r, green: &g, blue: &b, alpha: &a)
            func unit(_ x: CGFloat) -> Double { min(1, max(0, Double(x))) }
            color = RGBA(unit(r), unit(g), unit(b))
        }), supportsOpacity: false)
        .padding(.leading, 14).padding(.trailing, 10)
        .frame(minHeight: rowHeight)
        .background(chrome.quiet, in: .rect(cornerRadius: corner))
    }
}
