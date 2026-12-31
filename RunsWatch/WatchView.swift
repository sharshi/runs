import SwiftUI

struct WatchView: View {
    @Environment(TreadmillSensor.self) private var sensor
    @Environment(WatchWorkout.self) private var workout

    private var metric: Bool { Locale.current.measurementSystem == .metric }
    private var unit: Double { metric ? 1000 : 1609.344 }
    private var connected: Bool { sensor.link == .connected }

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    Circle().fill(connected ? .green : .orange).frame(width: 7, height: 7)
                    Text(connection)
                }
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "heart.fill").foregroundStyle(.red).font(.title3)
                    Text(workout.heartRate.map { "\(Int($0.rounded()))" } ?? "--").font(.system(size: 44, weight: .bold, design: .rounded))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Heart rate \(workout.heartRate.map { "\(Int($0.rounded()))" } ?? "not measured yet")")

                HStack {
                    number(String(format: "%.2f", workout.tally.meters / unit), metric ? "km" : "mi")
                    number(pace, metric ? "/km" : "/mi")
                }

                Button {
                    Task { if workout.phase == .running { await workout.stop() } else { await workout.start() } }
                } label: {
                    Text(workout.phase == .running ? "Stop" : "Start").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(workout.phase == .running ? .red : .green)
                .disabled(workout.phase == .starting || workout.phase == .saving)

                if workout.phase == .idle {
                    if sensor.demo {
                        Button("Leave demo") { sensor.endDemo() }
                    } else if !connected {
                        Button("Try a demo") { sensor.startDemo() }
                    }
                }

                if let message = workout.message { Text(message).font(.footnote).multilineTextAlignment(.center) }
            }
            .monospacedDigit()
        }
    }

    private var connection: String {
        if case .unavailable(let why) = sensor.link { return why }
        if sensor.demo { return "Demo" }
        if !connected { return "Looking for Treadmile" }
        return workout.tally.pretend && workout.phase == .running ? "Pretend run" : "Treadmile"
    }

    /// Slower than 30 minutes a mile or kilometer isn't a pace worth showing.
    private var pace: String {
        let speed = workout.tally.speed
        guard connected, workout.phase == .running, speed > unit / 1800 else { return "--:--" }
        return RunNumbers.clock(unit / speed)
    }

    private func number(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(.title2, design: .rounded).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
