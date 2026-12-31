import SwiftUI

@main
struct RunsApp: App {
    @State private var health: HealthStore
    @State private var looks: LookLibrary
    @State private var privacy = PrivacySettings()
    @State private var watcher: RunWatcher
    #if TREADMILE
    @State private var sensor = TreadmillSensor()
    @State private var treadmill = TreadmillStore()
    #endif

    init() {
        let health = HealthStore(), looks = LookLibrary()
        _health = State(initialValue: health)
        _looks = State(initialValue: looks)
        _watcher = State(initialValue: RunWatcher(health: health, looks: looks))
    }

    var body: some Scene {
        WindowGroup {
            WallView()
                .environment(health)
                .environment(looks)
                .environment(privacy)
                .environment(watcher)
                #if TREADMILE
                .environment(sensor)
                .environment(treadmill)
                #endif
        }
    }
}
