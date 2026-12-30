import SwiftUI

/// Treadmile, the treadmill sensor: the run it's counting, saving it, and calibration.
struct TreadmillView: View {
    @Environment(HealthStore.self) private var health
    @Environment(LookLibrary.self) private var looks
    @Environment(TreadmillSensor.self) private var sensor
    @Environment(TreadmillStore.self) private var treadmill
    @State private var message: String?
    @State private var busy = false
    @State private var byLaps = false
    /// The pulse count when calibration began, and the run it belongs to.
    @State private var mark: (session: Int, revolutions: Int)?
    @State private var amount = ""
    @State private var laps = ""

    private var metric: Bool { looks.current.metric }
    private func distance(_ meters: Double) -> String { String(format: "%.2f %@", meters / (metric ? 1000 : 1609.344), metric ? "km" : "mi") }

    var body: some View {
        @Bindable var treadmill = treadmill
        Form {
            current
            Section {
                Picker("Save to Apple Health", selection: $treadmill.saving) {
                    Text("Unless my Watch already did").tag(TreadmillSaving.unlessRecorded)
                    Text("Always").tag(TreadmillSaving.always)
                    Text("Never, my Watch records").tag(TreadmillSaving.never)
                }
                .pickerStyle(.inline).labelsHidden()
            } header: { Text("Save to Apple Health") } footer: {
                Text("Wearing a Watch? Start and stop the run in Treadmile on it, and there's nothing to save here. If you use Apple's Workout app instead, end that run before saving: Runs shows it with the sensor's distance, though Apple's Fitness app keeps the Watch's own figure.")
            }
            calibration
            if !treadmill.records.isEmpty { saved }
        }
        .navigationTitle("Treadmile").navigationBarTitleDisplayMode(.inline)
        .onAppear { sensor.start() }
        .onDisappear { sensor.stop() }
        .alert("Treadmile", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {} message: { Text(message ?? "") }
    }

    private var current: some View {
        Section {
            if case .unavailable(let why) = sensor.link {
                Text(why)
            } else if let s = sensor.status, sensor.link == .connected {
                LabeledContent("Belt", value: s.moving ? "Moving" : "Stopped")
                if s.active {
                    LabeledContent("Distance", value: distance(Double(s.revolutions) * sensor.circumference))
                    LabeledContent("Moving time", value: RunNumbers.clock(s.movingSeconds))
                    Button(s.simulated ? "End pretend run" : "Finish and save") { attempt { message = try await treadmill.finish(sensor) } }
                        .disabled(busy || (s.moving && !s.simulated))
                }
            } else {
                LabeledContent("Sensor", value: "Looking")
            }
        } header: { Text(sensor.status?.simulated == true ? "Pretend run" : "This run") } footer: {
            Text("The sensor counts on its own, so the phone can be anywhere while you run. Save before your next run: after 30 minutes' rest, moving the belt starts a new one.")
        }
    }

    private var calibration: some View {
        Section {
            LabeledContent("Belt travel per pulse", value: String(format: "%.1f mm", sensor.circumference * 1000))
            Picker("Method", selection: $byLaps) { Text("Known distance").tag(false); Text("Belt laps").tag(true) }.pickerStyle(.segmented)
            if let mark, let s = sensor.status, s.session == mark.session {
                let pulses = s.revolutions - mark.revolutions
                LabeledContent("Pulses counted", value: "\(pulses)")
                TextField(byLaps ? "Belt length in \(metric ? "cm" : "inches")" : "Distance covered in \(metric ? "km" : "miles")", text: $amount).keyboardType(.decimalPad)
                if byLaps { TextField("Times the mark came round", text: $laps).keyboardType(.numberPad) }
                Button("Use this") { finishCalibration(pulses) }
                Button("Cancel", role: .cancel) { self.mark = nil }
            } else {
                Button("Start counting") {
                    guard let s = sensor.status else { return }
                    // Before the first pulses there's no run yet, and the next one gets a new number.
                    if s.active { mark = (s.session, s.revolutions) } else { message = "Start the belt first, then tap Start counting." }
                }
                .disabled(sensor.link != .connected)
            }
        } header: { Text("Calibration") } footer: {
            Text(byLaps ? "Most accurate. Measure the whole belt loop, mark the belt, and count 10 or more times round." : "Walk at least half a mile, then enter what the treadmill shows.")
        }
    }

    private func finishCalibration(_ pulses: Int) {
        let number = { (s: String) in Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let result = byLaps
            ? TreadmillMath.circumference(beltMeters: number(amount) * (metric ? 0.01 : 0.0254), laps: Int(number(laps)), pulses: pulses)
            : TreadmillMath.circumference(meters: number(amount) * (metric ? 1000 : 1609.344), pulses: pulses)
        guard let result else { message = "Those numbers don't add up. Check them, and count at least 20 pulses."; return }
        sensor.calibrate(result)
        mark = nil; amount = ""; laps = ""
    }

    private var saved: some View {
        Section("Saved") {
            ForEach(treadmill.records) { r in
                VStack(alignment: .leading) {
                    LabeledContent(r.start.formatted(date: .abbreviated, time: .shortened), value: distance(r.meters))
                    if r.workout == nil {
                        Button("Add to Apple Health") { attempt { try await treadmill.addToHealth(r) } }
                    } else {
                        Button("Remove Runs' copy from Health") { attempt { try await treadmill.removeFromHealth(r) } }
                    }
                }
                .buttonStyle(.borderless).disabled(busy)
                .swipeActions { Button("Delete", role: .destructive) { attempt { try await treadmill.delete(r) } } }
            }
        }
    }

    /// Runs one thing at a time, reads Health again afterwards, and shows what went wrong.
    private func attempt(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await work() } catch { message = error.localizedDescription }
            await health.load()
        }
    }
}
