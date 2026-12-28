//
//  WeeklyMovieNightReminder.swift
//  Watchnow
//
//  "It's Friday — what are we watching?" A local notification every Friday
//  at 20:00, opt-in, that opens Movie Night.
//
//  Why it is not a repeating trigger. A repeating `UNCalendarNotification
//  Trigger` carries one fixed piece of content forever, and this reminder
//  rotates ten. So there is only ever ONE pending request: a one-shot for the
//  next Friday 20:00, and each time something runs, the schedule is brought
//  back to "exactly one request, for the next Friday, in the user's current
//  timezone". `reconcile` is that single operation, and it is idempotent —
//  safe to call from anywhere, as often as you like.
//
//  What calls it, because no single caller can be trusted to run:
//
//   - launch and every return to the foreground (`ContentView`) — the main
//     recovery path, and the only one that survives a restart, a reinstall
//     or a missed callback;
//   - the delegate, when the notification is delivered in the foreground
//     (`willPresent`) or tapped (`didReceive`) — this is what schedules the
//     *following* Friday promptly, with fresh copy;
//   - the existing background refresh;
//   - a timezone or significant time change while the app is running.
//
//  Until one of those runs after a delivery, no next reminder is pending: a
//  user who never opens the app and whose background refresh never runs gets
//  one reminder and then silence. That is inherent in rotating copy without a
//  server, and the reason it leans on so many triggers.
//
//  The request has no timezone of its own (just weekday/hour/minute), so iOS
//  keeps it at 20:00 *local* when the user travels or the clocks change.
//

import Foundation
import UIKit
import UserNotifications

@MainActor
enum WeeklyMovieNightReminder {

    // MARK: - Identity

    nonisolated static let identifier = "watchnow.weeklyMovieNight"

    /// userInfo marker the tap handler reads. A string route rather than a
    /// `DeepLink`, which names a title and has nothing to say here.
    nonisolated static let routeKey = "route"
    nonisolated static let movieNightRoute = "movieNight"

    /// Friday (weekday 6 in the Gregorian calendar, Sunday = 1) at 20:00.
    nonisolated static let trigger = DateComponents(hour: 20, minute: 0, weekday: 6)

    // MARK: - Copy

    struct Copy: Equatable {
        let title: String
        let body: String
    }

    /// The ten variations, in the order they were written. The index is what
    /// is persisted as "the last one used".
    static var variations: [Copy] {
        [
            Copy(title: String(localized: "It’s movie night! 🍿", comment: "Weekly Friday notification title"),
                 body: String(localized: "Friday is here. Find something great to watch tonight.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "What’s on tonight? 🎬", comment: "Weekly Friday notification title"),
                 body: String(localized: "Your next favorite movie might be one swipe away.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "Your couch is calling 🛋️", comment: "Weekly Friday notification title"),
                 body: String(localized: "Got plans tonight? We’ve got movies. Open WatchNow.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "Friday. Popcorn. Movie. 🍿", comment: "Weekly Friday notification title"),
                 body: String(localized: "All you’re missing is something good to watch. Let’s find it.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "Can’t decide what to watch?", comment: "Weekly Friday notification title"),
                 body: String(localized: "Let WatchNow help you find tonight’s movie.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "The weekend starts here 🎥", comment: "Weekly Friday notification title"),
                 body: String(localized: "Explore your watchlist and discover something for tonight.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "Movie night plans?", comment: "Weekly Friday notification title"),
                 body: String(localized: "Skip the endless scrolling. Find your next movie with WatchNow.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "One movie. One great night. ✨", comment: "Weekly Friday notification title"),
                 body: String(localized: "Open WatchNow and see what deserves your Friday night.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "Your watchlist misses you 👀", comment: "Weekly Friday notification title"),
                 body: String(localized: "There might be something in there you’ve been meaning to watch.", comment: "Weekly Friday notification body")),
            Copy(title: String(localized: "Lights off. Movie on. 🎬", comment: "Weekly Friday notification title"),
                 body: String(localized: "Make tonight a movie night. Find something worth watching.", comment: "Weekly Friday notification body"))
        ]
    }

    nonisolated static let variationCount = 10

    /// A random variation index that is never `last`, so two Fridays in a row
    /// never read the same. The generator is a parameter so tests can seed it.
    nonisolated static func pickVariation<G: RandomNumberGenerator>(excluding last: Int?,
                                                                    using generator: inout G) -> Int {
        let candidates = (0..<variationCount).filter { $0 != last }
        return candidates.randomElement(using: &generator) ?? 0
    }

    // MARK: - When

    /// The next Friday 20:00 strictly after `now`, in `calendar`'s timezone.
    /// At exactly 20:00 Friday it is already next week's.
    nonisolated static func nextFire(after now: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: trigger, matchingPolicy: .nextTime)
    }

    // MARK: - Reconcile

    /// What a reconcile found and did. Returned so tests and the debug menu
    /// can assert on it instead of reading logs.
    enum Outcome: Equatable {
        /// The preference is off; any pending request was removed.
        case disabled
        /// iOS would not deliver it (denied or never asked); nothing is
        /// pending. The preference is left as the user set it, so granting
        /// permission later resumes the reminders on the next reconcile.
        case unauthorized
        /// Exactly the right request was already pending.
        case alreadyScheduled(Date)
        /// A (new) request was added for this date, with this variation.
        case scheduled(Date, variation: Int)
        /// iOS refused the request.
        case failed
    }

    /// Two pending dates this close are the same Friday. `nextTriggerDate`
    /// is minute-exact, so this only absorbs rounding.
    private static let tolerance: TimeInterval = 60

    /// Reconciles are chained so two callers (launch and foreground fire back
    /// to back) can't both see "nothing pending" and both add.
    private static var tail: Task<Void, Never>?

    /// Bring iOS in line with the preference: exactly one pending request for
    /// the next Friday 20:00, or none at all. Idempotent.
    @discardableResult
    static func reconcile(using client: any NotificationCenterClient = LiveNotificationCenterClient(),
                          now: @escaping @Sendable () -> Date = { Date() },
                          calendar: Calendar = .current) async -> Outcome {
        let previous = tail
        let work = Task { () -> Outcome in
            await previous?.value
            return await perform(client: client, now: now(), calendar: calendar)
        }
        tail = Task { _ = await work.value }
        return await work.value
    }

    private static func perform(client: any NotificationCenterClient,
                                now: Date,
                                calendar: Calendar) async -> Outcome {

        guard AlertPreferences.weeklyMovieNightReminderEnabled else {
            await client.removePending(identifiers: [identifier])
            return .disabled
        }

        switch await client.authorizationStatus() {
        case .authorized, .provisional, .ephemeral:
            break
        default:
            await client.removePending(identifiers: [identifier])
            return .unauthorized
        }

        guard let expected = nextFire(after: now, calendar: calendar) else { return .failed }

        let pending = await client.pending().filter { $0.identifier == identifier }
        if pending.count == 1,
           let date = pending[0].fireDate,
           abs(date.timeIntervalSince(expected)) < tolerance {
            return .alreadyScheduled(expected)
        }

        // Stale (a delivered Friday's leftovers, a timezone change moved it),
        // duplicated, or missing: start from a clean slate.
        await client.removePending(identifiers: [identifier])

        var generator = SystemRandomNumberGenerator()
        let index = pickVariation(excluding: AlertPreferences.weeklyMovieNightLastVariation, using: &generator)
        let copy = variations[index]
        do {
            try await client.addOneShot(identifier: identifier,
                                        title: copy.title,
                                        body: copy.body,
                                        userInfo: [routeKey: movieNightRoute],
                                        matching: trigger)
        } catch {
            return .failed
        }
        AlertPreferences.weeklyMovieNightLastVariation = index
        return .scheduled(expected, variation: index)
    }

    // MARK: - Opt in / out

    enum ToggleResult: Equatable {
        case enabled
        case disabled
        /// iOS permission is off, so the preference was not turned on. The
        /// UI explains and links to Settings.
        case permissionDenied
    }

    /// The user flipped the switch.
    ///
    /// Turning on checks authorization first and never prompts twice: iOS
    /// is asked only while the answer is still undetermined (through the
    /// same `ReminderManager.requestAuthorization` every other prompt in the
    /// app uses), and a denial is reported rather than retried. Turning off
    /// cancels the pending request immediately.
    @discardableResult
    static func setEnabled(_ enabled: Bool,
                           using client: any NotificationCenterClient = LiveNotificationCenterClient(),
                           requestAuthorization: () async -> Bool = { await ReminderManager.requestAuthorization() },
                           now: @escaping @Sendable () -> Date = { Date() },
                           calendar: Calendar = .current) async -> ToggleResult {
        guard enabled else {
            AlertPreferences.weeklyMovieNightReminderEnabled = false
            await reconcile(using: client, now: now, calendar: calendar)
            return .disabled
        }

        switch await client.authorizationStatus() {
        case .authorized, .provisional, .ephemeral:
            break
        case .notDetermined:
            // The user asked for this in Settings, so this is the moment.
            // Recording it also retires the first-save explainer, which would
            // otherwise ask the same question a second time.
            AlertPreferences.didShowPermissionExplainer = true
            guard await requestAuthorization() else { return .permissionDenied }
        default:
            return .permissionDenied
        }

        AlertPreferences.weeklyMovieNightReminderEnabled = true
        await reconcile(using: client, now: now, calendar: calendar)
        return .enabled
    }

    // MARK: - Staying correct while running

    /// Re-reconcile when the clock or timezone changes under a running app.
    /// (A relaunch is covered by the launch reconcile.) Call once at start.
    static func startObservingClockChanges() {
        let center = NotificationCenter.default
        for name in [Notification.Name.NSSystemTimeZoneDidChange,
                     UIApplication.significantTimeChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in await reconcile() }
            }
        }
    }

    // MARK: - Tap routing

    /// True when a delivered notification's userInfo is this reminder's.
    nonisolated static func isMovieNightRoute(userInfo: [AnyHashable: Any]) -> Bool {
        (userInfo[routeKey] as? String) == movieNightRoute
    }
}
