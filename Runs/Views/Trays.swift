import SwiftUI

/// The scrolling stack of controls that most trays use.
private struct Tray<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView { VStack(spacing: 6) { content }.font(.subheadline).padding(.horizontal, 12).padding(.vertical, 10) }
            .scrollIndicators(.hidden)
            // Fades out rather than ending in a hard edge, which also shows there's more below.
            .mask { VStack(spacing: 0) { fade(.top); Color.black; fade(.bottom) } }
    }
    private func fade(_ edge: UnitPoint) -> some View { LinearGradient(colors: [.clear, .black], startPoint: edge, endPoint: edge == .top ? .bottom : .top).frame(height: 10) }
}

// MARK: Looks

/// Every saved look, drawn on the run you're editing, so you can compare them side by side.
struct LooksTray: View {
    let run: RunDetail?
    @Environment(LookLibrary.self) private var looks
    @Environment(\.chrome) private var chrome
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(ImageFormat.allCases) { shape($0) }
                Spacer(minLength: 0)
                if let mine = looks.saved.first(where: { $0.id == looks.current.id }), mine != looks.current {
                    pill("Update \(mine.name)") { looks.updateSaved() }
                }
                pill("Save look") { name = ""; naming = true }
            }
            .padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(looks.saved) { look in
                        Button { looks.use(look) } label: { LookThumbnail(run: run, look: look, selected: look.id == looks.current.id) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(look.id == looks.current.id ? .isSelected : [])
                            .contextMenu { Button("Delete look", systemImage: "trash", role: .destructive) { looks.delete(look) } }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 3)
            }
        }
        .padding(.vertical, 8)
        .alert("Name this look", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { looks.saveCurrent(as: name) }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Each size is shown as its own shape.
    private func shape(_ f: ImageFormat) -> some View {
        let chosen = f == looks.current.format
        return Button { looks.step { looks.current.format = f } } label: {
            RoundedRectangle(cornerRadius: 2.5).strokeBorder(lineWidth: 2)
                .aspectRatio(f.size.width / f.size.height, contentMode: .fit).frame(height: f == .square ? 16 : 22)
                .frame(width: 44, height: 44)
                .foregroundStyle(chosen ? chrome.ground : chrome.ink)
                .background(chosen ? chrome.ink : chrome.quiet, in: .rect(cornerRadius: 12))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(f.name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func pill(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 14).frame(minHeight: 44).background(chrome.quiet, in: .rect(cornerRadius: 12)).contentShape(.rect) }
            .buttonStyle(.plain)
    }
}

private struct LookThumbnail: View {
    let run: RunDetail?
    let look: ImageStyle
    let selected: Bool
    @Environment(LookLibrary.self) private var looks
    @Environment(PrivacySettings.self) private var privacy
    @Environment(\.chrome) private var chrome
    @State private var image: UIImage?

    private struct Request: Equatable { var run: String?; var style: ImageStyle; var hidden: Hidden }

    private var shown: ImageStyle {
        var s = look
        s.format = looks.current.format; s.stats = looks.current.stats; s.metric = looks.current.metric
        return s
    }

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Color(look.ground.ui)
                if let image { Image(uiImage: image).resizable().scaledToFit() }
            }
            .aspectRatio(shown.format.size.width / shown.format.size.height, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 6))
            .padding(4)
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? chrome.ink : .clear, lineWidth: 2) }
            Text(look.name).font(.caption.weight(selected ? .semibold : .regular)).lineLimit(1)
        }
        .task(id: Request(run: run?.id, style: shown, hidden: privacy.hidden)) {
            guard let run else { return }
            if let new = try? await ShareImage.make(run: run, style: shown, hidden: privacy.hidden, width: 360), !Task.isCancelled { image = new }
        }
    }
}

// MARK: Numbers

/// Everything known about the run. Solid tiles are on the card; tap one to add it or take it off.
struct NumbersTray: View {
    @Binding var style: ImageStyle
    let numbers: RunNumbers?
    @Environment(\.chrome) private var chrome
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Tray {
            Text("Solid numbers are on the card. Hold and drag to reorder. The first one is the big one.").font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize.isAccessibilitySize ? 2 : 3), spacing: 6) {
                // One list, so a tile that's added or taken off stays the same tile and simply moves.
                ForEach(style.stats + StatKind.allCases.filter { !style.stats.contains($0) }) { k in
                    tile(k, on: style.stats.contains(k))
                        .draggable(k.rawValue)
                        .dropDestination(for: String.self) { items, _ in items.first.flatMap(StatKind.init).map { place($0, at: k) } ?? false }
                        .contextMenu { if k != style.stats.first { Button("Make it the big one", systemImage: "arrow.up.to.line") { lead(k) } } }
                        .accessibilityAction(named: "Make it the big one") { lead(k) }
                }
            }
            .animation(.snappy, value: style.stats)
        }
        .sensoryFeedback(.selection, trigger: style.stats)
    }

    private func tile(_ k: StatKind, on: Bool) -> some View {
        let text = numbers?.text(k, metric: style.metric)
        return Button { if on { style.stats.removeAll { $0 == k } } else { style.stats.append(k) } } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(text?.value ?? "–").font(.system(.title2).weight(.bold).width(.condensed)).monospacedDigit()
                    if let unit = text?.unit, !unit.isEmpty { Text(unit).font(.system(.footnote).weight(.semibold).width(.condensed)) }
                }
                Text(k.label).font(.caption)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .padding(.horizontal, 12)
            .foregroundStyle(on ? chrome.ground : chrome.ink)
            .background(on ? chrome.ink : chrome.quiet, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(k.label)
        .accessibilityValue(text.map { "\($0.value) \($0.unit)" } ?? "Not recorded")
        .accessibilityHint(on ? "Takes it off the card" : "Adds it to the card")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func lead(_ k: StatKind) { style.stats = [k] + style.stats.filter { $0 != k } }

    /// Puts a number where another one on the card is, adding it if it wasn't on the card.
    private func place(_ k: StatKind, at target: StatKind) -> Bool {
        guard k != target, let to = style.stats.firstIndex(of: target) else { return false }
        var next = style.stats
        next.removeAll { $0 == k }
        next.insert(k, at: min(to, next.count))
        style.stats = next
        return true
    }
}

// MARK: Styling

struct MapTray: View {
    @Binding var style: ImageStyle
    var body: some View {
        Tray {
            Choice(nil, $style.map, MapKind.allCases.map { ($0, Text($0.name)) })
            Swatch("Background", $style.ground)
            if style.map != .none {
                Dial("Fade to background", $style.wash, 0...0.95)
                Dial("Map color", $style.saturation, 0...1)
                if style.map != .satellite {
                    Switch("Dark map", $style.mapDark)
                    Switch("Show places", $style.showPlaces)
                }
                Dial("Street and label size", $style.mapDetail, 2...4, step: 1)
                Dial("Tint strength", $style.tintStrength, 0...1)
                if style.tintStrength > 0 {
                    Swatch("Tint", $style.tint)
                    Choice(nil, $style.tintMode, TintMode.allCases.map { ($0, Text($0.name)) })
                }
            }
        }
    }
}

struct TextTray: View {
    @Binding var style: ImageStyle
    @Environment(\.chrome) private var chrome
    @State private var pickingFont = false

    private static let builtIn = [("system", "San Francisco"), ("rounded", "Rounded"), ("serif", "New York"), ("mono", "Mono")]
    /// Each name is written in its own typeface.
    private var fonts: [(String, Text)] {
        var list = Self.builtIn
        if !list.contains(where: { $0.0 == style.font }) { list.insert((style.font, style.font), at: 0) }
        return list.map { id, name in
            var s = ImageStyle(); s.font = id; s.condensed = false; s.weight = 0.6
            return (id, Text(name).font(Font(ShareImage.font(s, 16))))
        }
    }

    var body: some View {
        Tray {
            Choice(nil, $style.font, fonts)
            Button { pickingFont = true } label: {
                HStack { Text("More fonts"); Spacer(); Image(systemName: "chevron.right") }
                    .padding(.horizontal, 14).frame(minHeight: 46).background(chrome.quiet, in: .rect(cornerRadius: 12)).contentShape(.rect)
            }
            .buttonStyle(.plain)
            if style.font == "system" { Switch("Condensed", $style.condensed) }
            Dial("Weight", $style.weight, 0.3...0.9, step: 0.1) { w in
                ["Light", "Regular", "Medium", "Semibold", "Bold", "Heavy", "Black"][min(6, max(0, Int((w * 10).rounded()) - 3))]
            }
            Dial("Big number", $style.leadSize, 90...320)
            Dial("Other numbers", $style.statSize, 50...180)
            Switch("Match the route color", $style.matchText)
            if !style.matchText { Swatch("Numbers", $style.ink) }
            Switch("Labels", $style.showLabels)
            if style.showLabels {
                if !style.matchText { Swatch("Label color", $style.labelColor) }
                Dial("Label size", $style.labelSize, 22...56)
                Switch("Capital letters", $style.capsLabels)
            }
            Choice("Behind the numbers", $style.backing, TextBacking.allCases.map { ($0, Text($0.name)) })
            if style.backing != .none { Dial(style.backing == .glass ? "Glass tint" : style.backing == .fade ? "Fade strength" : "Outline strength", $style.textFade, 0...1) }
        }
        .sheet(isPresented: $pickingFont) { FontList(font: $style.font) }
    }
}

private struct FontList: View {
    @Binding var font: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private static let families = UIFont.familyNames.filter { !$0.hasPrefix(".") }.sorted()

    var body: some View {
        NavigationStack {
            List(Self.families.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { name in
                Button { font = name; dismiss() } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text("5.43 mi").font(.custom(name, size: 24)); Text(name).font(.footnote).foregroundStyle(.secondary) }
                        Spacer()
                        if name == font { Image(systemName: "checkmark").fontWeight(.semibold) }
                    }
                }
            }
            .searchable(text: $search)
            .navigationTitle("Fonts").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }
        .tint(.primary)
    }
}

struct RouteTray: View {
    @Binding var style: ImageStyle
    let hideEnds: Bool
    var body: some View {
        Tray {
            Swatch("Color", $style.routeColor)
            Switch("Blend into a second color", $style.routeGradient)
            if style.routeGradient { Swatch("Second color", $style.routeEnd) }
            Dial("Width", $style.routeWidth, 4...40)
            Dial("Outline", $style.outlineWidth, 0...24)
            Dial("Glow", $style.glow, 0...1)
            Switch("Mark start and finish", $style.markers).disabled(hideEnds)
            if hideEnds { Text("Start and finish are hidden. You can change that in Settings.").font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14) }
            Choice("Runs with no route", $style.indoor, IndoorShape.allCases.map { ($0, Text($0.name)) })
        }
    }
}

/// The border, and the space around everything.
struct FrameTray: View {
    @Binding var style: ImageStyle
    var body: some View {
        Tray {
            Switch("Border", $style.border)
            if style.border {
                Choice("Where the route passes", $style.edge, BorderEdge.allCases.map { ($0, Text($0.name)) })
                Swatch("Border color", $style.borderColor)
                Dial("Border width", $style.borderWidth, 1...24)
                Dial("Distance from edge", $style.borderInset, 20...110)
                Dial("Corners", $style.cornerRadius, 0...140)
                Dial("Opening size", $style.borderGap, 15...110)
                if style.edge == .fade { Dial("Fade length", $style.fadeLength, 20...300) }
            }
            Dial("Wrap numbers around the route", $style.spread, 0...2)
            Dial("Space around the route", $style.clearance, 15...110)
            Dial("Margin", $style.padding, 20...140)
        }
    }
}
