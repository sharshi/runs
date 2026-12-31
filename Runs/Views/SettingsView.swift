import SwiftUI

struct SettingsView: View {
    let runs: [RunSummary]
    @Environment(HealthStore.self) private var health
    @Environment(PrivacySettings.self) private var privacy
    @Environment(LookLibrary.self) private var looks
    @Environment(RunWatcher.self) private var watcher
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("randomGrid") private var random = true
    @State private var radius = 250.0
    @State private var busy = false
    @State private var painting = false
    @State private var problem: String?

    var body: some View {
        @Bindable var privacy = privacy
        @Bindable var looks = looks
        @Bindable var watcher = watcher
        NavigationStack {
            Form {
                Section {
                    Picker("Cards", selection: $random) { Text("A mix of looks").tag(true); Text("My look").tag(false) }
                        .pickerStyle(.inline).labelsHidden()
                } header: { Text("Cards") } footer: { Text(random ? "Every run gets its own look. Shuffle on the main screen changes them all." : "Every run uses the look you last chose.") }
                Section("Distance") {
                    Picker("Distance", selection: $looks.current.metric) { Text("Miles and feet").tag(false); Text("Kilometers and meters").tag(true) }
                        .pickerStyle(.inline).labelsHidden()
                }
                Section {
                    Toggle("Tell me about new runs", isOn: $watcher.on).tint(.green)
                    Toggle("Tell me when a recap is ready", isOn: $watcher.recaps).tint(.green)
                    if (watcher.on || watcher.recaps) && watcher.blocked {
                        Button("Turn on notifications in iPhone Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
                    }
                } header: { Text("Notifications") } footer: { Text("When a run syncs, you get a notification. Tap it to open the run in a new random look, ready to share. Recaps are announced on the first of the month.") }
                #if TREADMILE
                Section("Treadmile") {
                    NavigationLink("Treadmill sensor") { TreadmillView() }
                }
                #endif
                Section {
                    Toggle("Hide start and finish", isOn: $privacy.hideEnds).tint(.green)
                } header: { Text("Privacy") } footer: { Text("Leaves a stretch off each end of the line. Your stats still cover the whole run.") }
                Section {
                    Button(privacy.hidden.roads.isEmpty ? "Paint roads to hide" : "Change painted roads") { painting = true }.disabled(runs.isEmpty)
                } header: { Text("Roads") } footer: {
                    Text("Paint over the exact roads you want left out. Where a run starts or ends on a painted road, only the paint is cut, with no extra gap.")
                }
                Section {
                    if privacy.home != nil {
                        LabeledContent("Home area", value: "Hidden")
                        Button("Remove home area", role: .destructive) { privacy.home = nil }
                    } else {
                        VStack(alignment: .leading) {
                            LabeledContent("Size", value: "\(Int(radius)) m")
                            Slider(value: $radius, in: 150...600, step: 50) { Text("Home area size") }
                        }
                        Button(busy ? "Setting home area" : "Use the start of my latest run") { Task { await setHome() } }.disabled(busy || health.runs.isEmpty)
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                } header: { Text("Home area") } footer: {
                    Text("The route is never drawn inside this circle, on any run. The circle is off-center on purpose, so it doesn't point at your door. It stays on this phone.")
                }
                Section {
                    Button("Restore starter looks") { looks.restoreStarters() }.disabled(!looks.missingStarters)
                } footer: { Text("Brings back any starter look you deleted. Your own looks stay as they are.") }
                Section {
                    Link("Privacy policy", destination: URL(string: "https://github.com/sharshi/runs/blob/main/docs/privacy.md")!)
                    Link("Help and feedback", destination: URL(string: "https://github.com/sharshi/runs/issues")!)
                } header: { Text("About") } footer: {
                    #if TREADMILE
                    Text("Your runs come from Apple Health. The app only reads them, apart from the treadmill runs you save with its sensor. Sample routes use street data © OpenStreetMap contributors.")
                    #else
                    Text("Your runs come from Apple Health, and the app only reads them. Sample routes use street data © OpenStreetMap contributors.")
                    #endif
                }
            }
            .fullScreenCover(isPresented: $painting) { RoadPainter(runs: runs, start: privacy.hidden) }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .tint(.primary)
        .task { await watcher.refreshBlocked() }
    }

    private func setHome() async {
        busy = true; defer { busy = false }
        problem = nil
        for run in health.runs.prefix(10) {
            if let p = try? await health.detail(for: run).points.first { privacy.home = .around(lat: p.lat, lon: p.lon, radius: radius); return }
        }
        problem = "None of your last 10 runs has a GPS route."
    }
}
