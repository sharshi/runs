#if TREADMILE
import SwiftUI

/// How to build the treadmill sensor yourself. The safety notes come first, and the steps only once they're read.
struct TreadmillGuideView: View {
    @AppStorage("treadmileSafetyRead") private var read = false

    var body: some View {
        Form {
            Section {
                ForEach(BuildGuide.safety, id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
                if !read { Button("I understand, show the steps") { read = true }.fontWeight(.semibold) }
            } header: { Text("Before you start") }
            if read { steps }
        }
        .navigationTitle("Build a sensor").navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var steps: some View {
        Section {
            ForEach(BuildGuide.parts) { part in
                if let url = BuildGuide.link(part) {
                    Link(destination: url) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(part.name)
                            Text(part.note).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: { Text("1. Parts") } footer: {
            Text("These stores aren't ours, and we don't sell hardware. You also need a USB-C data cable, USB power, and a computer to load the firmware once.")
        }

        Section {
            WiringDiagram()
            step("With the board unplugged, push each wire's male end into the ATOM Lite and its female end onto the sensor.")
            step("Go by the labels on your sensor board. They differ between makers.")
            step("Never use the 5V pin: it can damage the board.")
        } header: { Text("2. Wiring") }

        Section {
            step("On a computer, install PlatformIO and download the project from the link below.")
            step("Plug in the ATOM Lite and run this in the project's treadmile/firmware folder:")
            Text("pio run -e atom -t upload").font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            step("A blinking blue light means it's ready.")
            step("Wave a magnet past the sensor. Each pass should give one white flash; if not, flip the magnet. Test this before mounting.")
            if let url = URL(string: "https://github.com/sharshi/runs/tree/main/treadmile/firmware") { Link("Firmware on GitHub", destination: url) }
        } header: { Text("3. Load the firmware and test") }

        Section {
            step("Unplug the treadmill first.")
            step("Fix the magnet to the end of the front roller, clear of the belt, so it can't fly off.")
            step("Fix the sensor a few millimeters from where the magnet passes, and tape the wires well away from moving parts.")
            step("Turn the belt by hand: one flash for each turn of the roller. Then put the cover back.")
        } header: { Text("4. Mount it") }

        Section {
            step("Go back to the Treadmill sensor screen and start the belt slowly.")
            step("Belt laps (most accurate): tap Start counting as a mark on the belt passes a point, count 10 or more laps, then enter the belt's length and the count.")
            step("Or known distance: walk at least half a mile and enter what the treadmill shows.")
        } header: { Text("5. Calibrate") }
    }

    private func step(_ text: String) -> some View { Text(text) }
}

/// Three wires, ATOM Lite on one side and the sensor on the other.
private struct WiringDiagram: View {
    private let wires: [(board: String, sensor: String, color: Color, name: String)] = [
        ("3V3", "VCC (+)", .red, "red"), ("GND", "GND (−)", .primary, "black"), ("G33", "S", .yellow, "yellow")
    ]

    var body: some View {
        VStack(spacing: 14) {
            HStack { Text("ATOM Lite"); Spacer(); Text("KY-003 sensor") }.font(.footnote.weight(.semibold))
            ForEach(wires, id: \.board) { wire in
                HStack(spacing: 8) {
                    Text(wire.board).frame(width: 44, alignment: .leading)
                    Capsule().fill(wire.color).frame(height: 5)
                    Text(wire.sensor).frame(width: 70, alignment: .trailing)
                }
                .font(.system(.body, design: .monospaced))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(wire.name) wire from \(wire.board) on the board to \(wire.sensor) on the sensor")
            }
        }
        .padding(.vertical, 6)
    }
}
#endif
