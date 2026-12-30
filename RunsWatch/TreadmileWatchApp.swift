import SwiftUI

/// Treadmile on the Watch: records a treadmill run, with distance from the sensor on the roller.
@main
struct TreadmileWatchApp: App {
    @State private var sensor: TreadmillSensor
    @State private var workout: WatchWorkout

    init() {
        let sensor = TreadmillSensor()
        _sensor = State(initialValue: sensor)
        _workout = State(initialValue: WatchWorkout(sensor: sensor))
    }

    var body: some Scene {
        WindowGroup {
            WatchView()
                .environment(sensor)
                .environment(workout)
                .onAppear { sensor.start() }
        }
    }
}
