import HealthKit
import Observation
import UIKit
import UserNotifications

/// Tells you when a new run reaches Apple Health, even if the app isn't open. Tapping the notification opens
/// that run in a new random look.
@MainActor @Observable
final class RunWatcher: NSObject, UNUserNotificationCenterDelegate {
    /// What a tapped notification should open. The wall clears it once it has.
    enum Tapped: Equatable { case run(String), newest, recap(FilmPeriod) }
    var tapped: Tapped?
    /// You turned notifications off for the app in iPhone Settings.
    private(set) var blocked = false
    var on: Bool {
        didSet {
            guard on != oldValue else { return }
            UserDefaults.standard.set(on, forKey: "notifyNewRuns")
            Task { await settle() }
        }
    }

    /// Whether to say when a month's or year's recap is ready.
    var recaps: Bool {
        didSet {
            guard recaps != oldValue else { return }
            UserDefaults.standard.set(recaps, forKey: "notifyRecaps")
            Task { await settle() }
        }
    }

    @ObservationIgnored private let health: HealthStore
    @ObservationIgnored private let looks: LookLibrary
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var observer: HKObserverQuery?
    @ObservationIgnored private var checking: Task<Void, Never>?

    private static let running = HKQuery.predicateForWorkouts(with: .running)
    /// Used when Health was locked, so the notification couldn't say which run it was.
    private static let unnamed = "new-run"

    init(health: HealthStore, looks: LookLibrary) {
        self.health = health; self.looks = looks
        on = UserDefaults.standard.object(forKey: "notifyNewRuns") as? Bool ?? true
        recaps = UserDefaults.standard.object(forKey: "notifyRecaps") as? Bool ?? true
        super.init()
        // Both have to be in place before launch finishes, or iOS drops the wake-up and the tap.
        UNUserNotificationCenter.current().delegate = self
        listen()
    }

    /// Call once Health access has been answered. Asks to send notifications the first time.
    func settle() async {
        listen()
        guard HKHealthStore.isHealthDataAvailable() else { return }
        if on || recaps { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        await planRecap(newest: health.runs.first?.date)
        if on {
            try? await store.enableBackgroundDelivery(for: .workoutType(), frequency: .immediate)
        } else {
            try? await store.disableBackgroundDelivery(for: .workoutType())
        }
        await refreshBlocked()
    }

    func refreshBlocked() async { blocked = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied }

    // MARK: Watching Health

    private func listen() {
        guard observer == nil, HKHealthStore.isHealthDataAvailable() else { return }
        let query = HKObserverQuery(sampleType: .workoutType(), predicate: Self.running) { [weak self] _, done, error in
            Task { @MainActor in
                // Fails until you've answered the Health prompt. `settle` tries again after that.
                if let error, (error as? HKError)?.code != .errorDatabaseInaccessible { self?.observer = nil } else { await self?.check() }
                // Health stops waking the app if this isn't called.
                done()
            }
        }
        observer = query
        store.execute(query)
    }

    /// One at a time, so two wake-ups close together can't announce the same run twice.
    private func check() async {
        let before = checking
        let mine = Task { await before?.value; await look() }
        checking = mine
        await mine.value
    }

    private func look() async {
        let known = UserDefaults.standard.data(forKey: "runAnchor").flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let center = UNUserNotificationCenter.current(), open = UIApplication.shared.applicationState == .active
        do {
            let found = try await HKAnchoredObjectQueryDescriptor(predicates: [.workout(Self.running)], anchor: known).result(for: store)
            if let data = try? NSKeyedArchiver.archivedData(withRootObject: found.newAnchor, requiringSecureCoding: true) { UserDefaults.standard.set(data, forKey: "runAnchor") }
            // The first look only learns which runs already exist.
            guard known != nil, let newest = found.addedSamples.max(by: { $0.startDate < $1.startDate }) else { return }
            await planRecap(newest: newest.startDate)
            if open {
                if health.state == .ready { await health.load() }
                return
            }
            // Importing old runs from another app isn't news.
            guard on, newest.endDate > Date(timeIntervalSinceNow: -2 * 86_400) else { return }
            center.removeDeliveredNotifications(withIdentifiers: [Self.unnamed])
            let run = HealthStore.summary(newest)
            var n = RunNumbers(); n.meters = run.meters; n.seconds = run.seconds
            let metric = looks.current.metric
            let distance = n.text(.distance, metric: metric).map { "\($0.value) \($0.unit) in " } ?? ""
            await post(run.id, title: run.name, body: "\(distance)\(RunNumbers.clock(run.seconds)). Tap for a card to share.", run: run.id)
        } catch let error as HKError where error.code == .errorDatabaseInaccessible {
            // The phone is locked, so the run can't be read yet. Health only wakes the app when something changed.
            if on && !open && known != nil { await post(Self.unnamed, title: "New run", body: "Tap for a card to share.", run: nil) }
        } catch {}
    }

    /// Sets up the notification for the first of next month, 9 in the morning. Only if there's a run this month:
    /// it's called whenever one arrives, so an empty month stays quiet. January 1 announces the year.
    private func planRecap(newest: Date?) async {
        let center = UNUserNotificationCenter.current(), calendar = Calendar.current
        let waiting = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("recap-") }
        guard recaps else { center.removePendingNotificationRequests(withIdentifiers: waiting); return }
        guard let newest, calendar.isDate(newest, equalTo: .now, toGranularity: .month), let month = calendar.dateInterval(of: .month, for: .now) else { return }
        let now = calendar.dateComponents([.year, .month], from: .now), december = now.month == 12
        let period = FilmPeriod(year: now.year ?? 0, month: december ? nil : now.month)
        let content = UNMutableNotificationContent()
        content.title = "Your \(period.name) recap is ready"
        content.body = december ? "Every run of the year in one film. December has its own too." : "Every run of the month in one film."
        content.sound = .default
        content.userInfo = ["recapYear": period.year, "recapMonth": period.month ?? 0]
        var when = calendar.dateComponents([.year, .month, .day], from: month.end); when.hour = 9
        try? await center.add(UNNotificationRequest(identifier: "recap-\(period.year)-\(now.month ?? 0)", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }

    private func post(_ id: String, title: String, body: String, run: String?) async {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default
        if let run { content.userInfo = ["run": run] }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // MARK: Taps

    // Not the async version of this: it finishes off the main thread, and iOS then stops the app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo, run = info["run"] as? String
        let recap = (info["recapYear"] as? Int).map { y in FilmPeriod(year: y, month: (info["recapMonth"] as? Int).flatMap { $0 > 0 ? $0 : nil }) }
        Task { @MainActor in
            tapped = recap.map(Tapped.recap) ?? run.map(Tapped.run) ?? .newest
            done()
        }
    }
}
