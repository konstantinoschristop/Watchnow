//
//  WeeklyMovieNightReminderTests.swift
//  WatchnowTests
//
//  The Friday reminder's guarantees, proved without waiting for a Friday:
//  when it fires, that the copy rotates without repeating, that there is only
//  ever one pending request, that opting out removes it, that a relaunch
//  repairs a broken schedule, and what happens when iOS says no.
//
//  A fake `NotificationCenterClient` stands in for iOS, so the pending set is
//  inspectable. Dates run in a fixed non-UTC calendar for the same reason
//  `AlertPlannerTests` does: "Friday 20:00 *local*" is the whole point.
//

import XCTest
import UserNotifications
@testable import Watchnow

// MARK: - Fake iOS

private final class FakeCenter: NotificationCenterClient, @unchecked Sendable {

    var status: UNAuthorizationStatus = .authorized
    var calendar: Calendar
    var requests: [(id: String, title: String, body: String, userInfo: [String: String], fire: Date)] = []
    var failAdds = false
    var addCount = 0

    init(calendar: Calendar) { self.calendar = calendar }

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func pending() async -> [PendingRequest] {
        requests.map { PendingRequest(identifier: $0.id, fireDate: $0.fire) }
    }

    func add(_ alert: PlannedAlert) async throws {}

    func addOneShot(identifier: String, title: String, body: String,
                    userInfo: [String: String], matching: DateComponents) async throws {
        if failAdds { throw NSError(domain: "fake", code: 1) }
        addCount += 1
        // iOS replaces a pending request that shares an identifier.
        requests.removeAll { $0.id == identifier }
        // Resolve the one-shot the way iOS does: the next time it matches.
        let fire = calendar.nextDate(after: currentNow, matching: matching, matchingPolicy: .nextTime)!
        requests.append((identifier, title, body, userInfo, fire))
    }

    func removePending(identifiers: [String]) async {
        requests.removeAll { identifiers.contains($0.id) }
    }

    /// Set by the test before each call so `addOneShot` can resolve "next".
    var currentNow = Date()
}

// MARK: - Fixtures

private let zone = TimeZone(identifier: "America/New_York")!

private let nyCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
}()

private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, calendar: Calendar = nyCalendar) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

/// A seeded generator, so "random" tests are reproducible.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// 2026-12-28 is a Monday; Friday is the 1st of January 2027.
private let monday = date(2026, 12, 28, 10, 0)

@MainActor
final class WeeklyMovieNightReminderTests: XCTestCase {

    override func setUp() async throws {
        AlertPreferences.reset()
    }

    override func tearDown() async throws {
        AlertPreferences.reset()
    }

    private func reconcile(_ center: FakeCenter, at now: Date) async -> WeeklyMovieNightReminder.Outcome {
        center.currentNow = now
        return await WeeklyMovieNightReminder.reconcile(using: center, now: { now }, calendar: nyCalendar)
    }

    // MARK: - When

    func testNextFireIsTheComingFridayAtEight() {
        let fire = WeeklyMovieNightReminder.nextFire(after: monday, calendar: nyCalendar)!
        XCTAssertEqual(fire, date(2027, 1, 1, 20, 0))
        let parts = nyCalendar.dateComponents([.weekday, .hour, .minute], from: fire)
        XCTAssertEqual(parts.weekday, 6)
        XCTAssertEqual(parts.hour, 20)
        XCTAssertEqual(parts.minute, 0)
    }

    func testFridayBeforeEightIsTonight() {
        let fire = WeeklyMovieNightReminder.nextFire(after: date(2027, 1, 1, 19, 59), calendar: nyCalendar)!
        XCTAssertEqual(fire, date(2027, 1, 1, 20, 0))
    }

    func testFridayAtOrAfterEightIsNextWeek() {
        XCTAssertEqual(WeeklyMovieNightReminder.nextFire(after: date(2027, 1, 1, 20, 0), calendar: nyCalendar)!,
                       date(2027, 1, 8, 20, 0))
        XCTAssertEqual(WeeklyMovieNightReminder.nextFire(after: date(2027, 1, 1, 22, 30), calendar: nyCalendar)!,
                       date(2027, 1, 8, 20, 0))
    }

    func testStaysAtEightLocalAcrossDaylightSaving() {
        // Friday 12 March 2027 is the eve of US spring-forward (Sunday 14th).
        let before = WeeklyMovieNightReminder.nextFire(after: date(2027, 3, 12, 21, 0), calendar: nyCalendar)!
        let parts = nyCalendar.dateComponents([.year, .month, .day, .hour], from: before)
        XCTAssertEqual(parts.day, 19)
        XCTAssertEqual(parts.hour, 20)
    }

    func testTriggerComponentsAreFridayEightWithNoTimezone() {
        let trigger = WeeklyMovieNightReminder.trigger
        XCTAssertEqual(trigger.weekday, 6)
        XCTAssertEqual(trigger.hour, 20)
        XCTAssertEqual(trigger.minute, 0)
        XCTAssertNil(trigger.timeZone, "A floating trigger is what keeps it at 20:00 local when the user travels")
    }

    // MARK: - Copy

    func testThereAreTenDistinctVariations() {
        let copies = WeeklyMovieNightReminder.variations
        XCTAssertEqual(copies.count, 10)
        XCTAssertEqual(Set(copies.map(\.title)).count, 10)
        XCTAssertTrue(copies.allSatisfy { !$0.title.isEmpty && !$0.body.isEmpty })
    }

    func testVariationsAreTheSpecifiedCopy() {
        let copies = WeeklyMovieNightReminder.variations
        XCTAssertEqual(copies.first, .init(title: "It’s movie night! 🍿",
                                           body: "Friday is here. Find something great to watch tonight."))
        XCTAssertEqual(copies.last, .init(title: "Lights off. Movie on. 🎬",
                                          body: "Make tonight a movie night. Find something worth watching."))
    }

    func testPickNeverRepeatsTheLastVariation() {
        var generator = SeededGenerator(state: 42)
        var last: Int? = nil
        for _ in 0..<2_000 {
            let next = WeeklyMovieNightReminder.pickVariation(excluding: last, using: &generator)
            XCTAssertNotEqual(next, last)
            XCTAssertTrue((0..<10).contains(next))
            last = next
        }
    }

    func testPickActuallyVaries() {
        var generator = SeededGenerator(state: 7)
        var seen = Set<Int>()
        var last: Int? = nil
        for _ in 0..<200 {
            let next = WeeklyMovieNightReminder.pickVariation(excluding: last, using: &generator)
            seen.insert(next)
            last = next
        }
        XCTAssertEqual(seen.count, 10, "every variation should come up")
    }

    // MARK: - Scheduling

    func testEnabledReconcileSchedulesExactlyOneForNextFriday() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)

        let outcome = await reconcile(center, at: monday)

        guard case let .scheduled(fire, variation) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(fire, date(2027, 1, 1, 20, 0))
        XCTAssertEqual(center.requests.count, 1)
        XCTAssertEqual(center.requests[0].id, "watchnow.weeklyMovieNight")
        XCTAssertEqual(center.requests[0].fire, fire)
        XCTAssertEqual(center.requests[0].title, WeeklyMovieNightReminder.variations[variation].title)
        XCTAssertEqual(center.requests[0].userInfo, ["route": "movieNight"])
        XCTAssertEqual(AlertPreferences.weeklyMovieNightLastVariation, variation)
    }

    func testReconcilingAgainDoesNotDuplicateOrChangeTheCopy() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        _ = await reconcile(center, at: monday)
        let first = center.requests[0]

        for _ in 0..<5 {
            let outcome = await reconcile(center, at: monday.addingTimeInterval(3_600))
            XCTAssertEqual(outcome, .alreadyScheduled(date(2027, 1, 1, 20, 0)))
        }

        XCTAssertEqual(center.requests.count, 1)
        XCTAssertEqual(center.requests[0].title, first.title)
        XCTAssertEqual(center.addCount, 1, "a no-op reconcile must not touch iOS")
    }

    func testConcurrentReconcilesLeaveOnePendingRequest() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        center.currentNow = monday

        async let a = WeeklyMovieNightReminder.reconcile(using: center, now: { monday }, calendar: nyCalendar)
        async let b = WeeklyMovieNightReminder.reconcile(using: center, now: { monday }, calendar: nyCalendar)
        async let c = WeeklyMovieNightReminder.reconcile(using: center, now: { monday }, calendar: nyCalendar)
        _ = await (a, b, c)

        XCTAssertEqual(center.requests.count, 1)
        XCTAssertEqual(center.addCount, 1)
    }

    func testAfterDeliveryTheFollowingFridayIsScheduledWithDifferentCopy() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        _ = await reconcile(center, at: monday)
        let deliveredTitle = center.requests[0].title

        // iOS removes a request once it has been delivered.
        await center.removePending(identifiers: [WeeklyMovieNightReminder.identifier])
        let outcome = await reconcile(center, at: date(2027, 1, 1, 20, 0, calendar: nyCalendar).addingTimeInterval(2))

        guard case let .scheduled(fire, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(fire, date(2027, 1, 8, 20, 0))
        XCTAssertNotEqual(center.requests[0].title, deliveredTitle, "no two consecutive Fridays share copy")
    }

    func testManyWeeksNeverRepeatConsecutively() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        var now = monday
        var previous: String?
        for _ in 0..<60 {
            _ = await reconcile(center, at: now)
            let title = center.requests[0].title
            XCTAssertNotEqual(title, previous)
            previous = title
            // Deliver, then move just past it.
            let fire = center.requests[0].fire
            await center.removePending(identifiers: [WeeklyMovieNightReminder.identifier])
            now = fire.addingTimeInterval(5)
        }
    }

    // MARK: - Opt in / out

    func testIsOffByDefaultAndAuthorizationAloneDoesNotEnableIt() async {
        XCTAssertFalse(AlertPreferences.weeklyMovieNightReminderEnabled)
        let center = FakeCenter(calendar: nyCalendar)   // fully authorized

        let outcome = await reconcile(center, at: monday)

        XCTAssertEqual(outcome, .disabled)
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testTurningOnSchedulesAndPersists() async {
        let center = FakeCenter(calendar: nyCalendar)
        center.currentNow = monday

        let result = await WeeklyMovieNightReminder.setEnabled(
            true, using: center, requestAuthorization: { XCTFail("already authorized"); return false },
            now: { monday }, calendar: nyCalendar)

        XCTAssertEqual(result, .enabled)
        XCTAssertTrue(AlertPreferences.weeklyMovieNightReminderEnabled)
        XCTAssertEqual(center.requests.count, 1)
    }

    func testTurningOffCancelsThePendingRequest() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        _ = await reconcile(center, at: monday)
        XCTAssertEqual(center.requests.count, 1)

        let result = await WeeklyMovieNightReminder.setEnabled(
            false, using: center, now: { monday }, calendar: nyCalendar)

        XCTAssertEqual(result, .disabled)
        XCTAssertFalse(AlertPreferences.weeklyMovieNightReminderEnabled)
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testNothingReappearsAfterOptOutEvenOnRelaunch() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        _ = await reconcile(center, at: monday)
        _ = await WeeklyMovieNightReminder.setEnabled(false, using: center, now: { monday }, calendar: nyCalendar)

        // A late delegate callback or a relaunch must not bring it back.
        for _ in 0..<3 { _ = await reconcile(center, at: monday.addingTimeInterval(86_400)) }
        XCTAssertTrue(center.requests.isEmpty)
    }

    // MARK: - Permission

    func testDeniedRefusesToEnableAndDoesNotPrompt() async {
        let center = FakeCenter(calendar: nyCalendar)
        center.status = .denied

        let result = await WeeklyMovieNightReminder.setEnabled(
            true, using: center, requestAuthorization: { XCTFail("must never re-prompt after a denial"); return false },
            now: { monday }, calendar: nyCalendar)

        XCTAssertEqual(result, .permissionDenied)
        XCTAssertFalse(AlertPreferences.weeklyMovieNightReminderEnabled)
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testNotDeterminedAsksOnceAndEnablesOnYes() async {
        let center = FakeCenter(calendar: nyCalendar)
        center.status = .notDetermined
        var asked = 0

        let result = await WeeklyMovieNightReminder.setEnabled(
            true, using: center,
            requestAuthorization: { asked += 1; center.status = .authorized; return true },
            now: { monday }, calendar: nyCalendar)

        XCTAssertEqual(asked, 1)
        XCTAssertEqual(result, .enabled)
        XCTAssertEqual(center.requests.count, 1)
    }

    func testNotDeterminedStaysOffWhenTheUserSaysNo() async {
        let center = FakeCenter(calendar: nyCalendar)
        center.status = .notDetermined

        let result = await WeeklyMovieNightReminder.setEnabled(
            true, using: center, requestAuthorization: { center.status = .denied; return false },
            now: { monday }, calendar: nyCalendar)

        XCTAssertEqual(result, .permissionDenied)
        XCTAssertFalse(AlertPreferences.weeklyMovieNightReminderEnabled)
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testProvisionalCountsAsAuthorized() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        center.status = .provisional

        let outcome = await reconcile(center, at: monday)

        guard case .scheduled = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(center.requests.count, 1)
    }

    func testRevokingPermissionClearsPendingButKeepsThePreference() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        _ = await reconcile(center, at: monday)

        center.status = .denied
        let revoked = await reconcile(center, at: monday)
        XCTAssertEqual(revoked, .unauthorized)
        XCTAssertTrue(center.requests.isEmpty)
        XCTAssertTrue(AlertPreferences.weeklyMovieNightReminderEnabled)

        // ...and granting it again in iOS Settings resumes on the next launch.
        center.status = .authorized
        let resumed = await reconcile(center, at: monday)
        guard case .scheduled = resumed else { return XCTFail("\(resumed)") }
        XCTAssertEqual(center.requests.count, 1)
    }

    // MARK: - Repair

    func testRelaunchRepairsAStaleRequest() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        // A leftover pointing at the wrong day (say, after a timezone move).
        center.currentNow = monday
        center.requests = [(WeeklyMovieNightReminder.identifier, "old", "old", [:], date(2027, 1, 5, 20, 0))]

        let outcome = await reconcile(center, at: monday)

        guard case .scheduled = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(center.requests.count, 1)
        XCTAssertEqual(center.requests[0].fire, date(2027, 1, 1, 20, 0))
    }

    func testTimezoneChangeMovesTheReminderToLocalEight() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        var london = Calendar(identifier: .gregorian)
        london.timeZone = TimeZone(identifier: "Europe/London")!

        let center = FakeCenter(calendar: nyCalendar)
        _ = await reconcile(center, at: monday)
        XCTAssertEqual(center.requests[0].fire, date(2027, 1, 1, 20, 0))

        // The user lands in London; the stored request still says 01:00 there.
        center.calendar = london
        center.requests[0].fire = date(2027, 1, 1, 1, 0, calendar: london)
        center.currentNow = monday
        let outcome = await WeeklyMovieNightReminder.reconcile(using: center, now: { monday }, calendar: london)

        guard case .scheduled = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(center.requests.count, 1)
        XCTAssertEqual(center.requests[0].fire, date(2027, 1, 1, 20, 0, calendar: london))
    }

    func testRefusedAddReportsFailureAndDoesNotRecordTheCopy() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        center.failAdds = true

        let failed = await reconcile(center, at: monday)
        XCTAssertEqual(failed, .failed)
        XCTAssertNil(AlertPreferences.weeklyMovieNightLastVariation)
        XCTAssertTrue(center.requests.isEmpty)
    }

    // MARK: - Coexistence and routing

    func testItsIdentifierIsOutsideTheAutoAlertNamespace() {
        // `AlertScheduler` removes every pending request with the `auto.`
        // prefix that isn't in its plan; this one must never be mistaken.
        XCTAssertFalse(WeeklyMovieNightReminder.identifier.hasPrefix(AlertPlanner.autoPrefix))
        XCTAssertFalse(WeeklyMovieNightReminder.identifier.hasPrefix("reminder."))
    }

    func testUnrelatedPendingRequestsAreUntouched() async {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        let center = FakeCenter(calendar: nyCalendar)
        center.requests = [("reminder.title.42", "Bell", "x", [:], date(2027, 2, 1, 9, 0)),
                           ("auto.episode.7", "Episode", "x", [:], date(2027, 2, 2, 18, 0))]

        _ = await reconcile(center, at: monday)
        _ = await WeeklyMovieNightReminder.setEnabled(false, using: center, now: { monday }, calendar: nyCalendar)

        XCTAssertEqual(Set(center.requests.map(\.id)), ["reminder.title.42", "auto.episode.7"])
    }

    func testRouteIsRecognisedAndTitleDeepLinksAreNot() {
        XCTAssertTrue(WeeklyMovieNightReminder.isMovieNightRoute(userInfo: ["route": "movieNight"]))
        XCTAssertFalse(WeeklyMovieNightReminder.isMovieNightRoute(userInfo: [:]))
        XCTAssertFalse(WeeklyMovieNightReminder.isMovieNightRoute(userInfo: DeepLink(id: 1, mediaType: .movie).userInfo))
        // And the existing decoder must not mistake it for a title.
        XCTAssertNil(DeepLinkRouter.decode(userInfo: ["route": "movieNight"]))
    }

    func testOpeningMovieNightRaisesTheRouterFlag() {
        let router = DeepLinkRouter.shared
        router.movieNightRequested = false
        router.openMovieNight()
        XCTAssertTrue(router.movieNightRequested)
        router.movieNightRequested = false
    }

    // MARK: - Localization

    /// Every English sentence the feature can show, looked up in each
    /// language's compiled table. A missing translation falls back to the key
    /// silently in the app, so this is what notices one going missing.
    func testEveryStringIsTranslatedInEveryShippedLanguage() throws {
        let english = WeeklyMovieNightReminder.variations.flatMap { [$0.title, $0.body] } + [
            "Weekly Movie Night Reminder",
            "Get a little reminder every Friday at 20:00.",
            "Notifications are turned off for WatchNow in iOS Settings, so this reminder can’t be delivered.",
            "Opens Movie Night when you tap the notification on Friday evening."
        ]
        XCTAssertEqual(english.count, 24)

        for language in ["de", "el", "es", "fr", "pt-BR"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"),
                                     "no \(language).lproj in the app bundle")
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in english {
                let sentinel = "\u{0}missing"
                let value = bundle.localizedString(forKey: key, value: sentinel, table: nil)
                XCTAssertNotEqual(value, sentinel, "\(language): no translation for “\(key)”")
                XCTAssertNotEqual(value, key, "\(language): “\(key)” is still English")
                XCTAssertFalse(value.isEmpty)
            }
        }
    }

    /// The Movie Night results screen's own strings, same check as above.
    func testMovieNightResultsStringsAreTranslatedInEveryShippedLanguage() throws {
        let english = [
            "Your Matches Tonight", "Pick a Movie", "Picking…", "It's %@!", "%@, rated %@",
            "You kept %lld titles. Tap any to explore.",
            "You kept this one. Tap it to explore.",
            "You both kept %lld titles. Tap any to explore.",
            "You both kept this one. Tap it to explore.",
            "Everyone kept %lld titles. Tap any to explore.",
            "Everyone kept this one. Tap it to explore."
        ]
        for language in ["de", "el", "es", "fr", "pt-BR"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"),
                                     "no \(language).lproj in the app bundle")
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in english {
                let sentinel = "\u{0}missing"
                let value = bundle.localizedString(forKey: key, value: sentinel, table: nil)
                XCTAssertNotEqual(value, sentinel, "\(language): no translation for “\(key)”")
                XCTAssertNotEqual(value, key, "\(language): “\(key)” is still English")
            }
        }
    }

    func testTheEnglishCopyIsTheOriginalSpecExactly() {
        let expected: [(String, String)] = [
            ("It’s movie night! 🍿", "Friday is here. Find something great to watch tonight."),
            ("What’s on tonight? 🎬", "Your next favorite movie might be one swipe away."),
            ("Your couch is calling 🛋️", "Got plans tonight? We’ve got movies. Open WatchNow."),
            ("Friday. Popcorn. Movie. 🍿", "All you’re missing is something good to watch. Let’s find it."),
            ("Can’t decide what to watch?", "Let WatchNow help you find tonight’s movie."),
            ("The weekend starts here 🎥", "Explore your watchlist and discover something for tonight."),
            ("Movie night plans?", "Skip the endless scrolling. Find your next movie with WatchNow."),
            ("One movie. One great night. ✨", "Open WatchNow and see what deserves your Friday night."),
            ("Your watchlist misses you 👀", "There might be something in there you’ve been meaning to watch."),
            ("Lights off. Movie on. 🎬", "Make tonight a movie night. Find something worth watching.")
        ]
        let actual = WeeklyMovieNightReminder.variations
        XCTAssertEqual(actual.count, expected.count)
        for (copy, want) in zip(actual, expected) {
            XCTAssertEqual(copy.title, want.0)
            XCTAssertEqual(copy.body, want.1)
        }
    }

    func testPreferenceKeyAndLocality() {
        AlertPreferences.weeklyMovieNightReminderEnabled = true
        XCTAssertNotNil(UserDefaults.standard.object(forKey: "weeklyMovieNightReminderEnabled"))
        XCTAssertFalse(CloudSync.syncedKeys.contains("weeklyMovieNightReminderEnabled"),
                       "notification permission is per device, so this switch must not sync")
    }
}
