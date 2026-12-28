//
//  RegressionTourUITests.swift
//  WatchnowUITests
//
//  One walk through the app's key screens, capturing each with `Harness`.
//
//  Written to be run by the harness scripts against prebuilt builds of the
//  app (see `harness/harness-run.sh`), so it relies only on what every build
//  shares: the bundle id and the accessibility labels the views set. The
//  walk is deliberately the same every time — the hero carousel paused on
//  its first slide, every scroll a fixed-distance drag with no fling — so
//  that two builds given the same TMDB data produce the same captures, and
//  any difference left is layout.
//
//  Two tests, one per phase, because they need different starting data and
//  only the script (outside the simulator) can arrange that:
//
//  - `testOnboardingTour` expects a fresh install: it walks onboarding,
//    skipping every step, to the empty watchlist.
//  - `testRegressionTour` expects the fixture watchlist harness-run.sh
//    seeds (`harness/fixtures/watchlist.plist`: 19 titles, folders "Family"
//    and "Date Night", where each title streams). Details pages are reached
//    from that watchlist, so they show the same titles every run; the feeds,
//    search and provider pages are live TMDB data.
//
//  Each flow is fenced: if one can't find what it needs it is logged as
//  FAILED in `_run-log.txt`, the app is brought back to a tab root (or
//  relaunched), and the walk carries on, so one missing control costs one
//  flow rather than the run.
//
//  Skipped unless `HARNESS_OUT` (or `HARNESS_RUN=1`) is set, so a plain
//  `xcodebuild test` never walks it (the testable is also unchecked in the
//  scheme's test action).
//

import XCTest

struct FlowFailure: Error, CustomStringConvertible {
    let description: String
}

@MainActor
final class RegressionTourUITests: XCTestCase {

    private var app: XCUIApplication!
    private var h: Harness!
    private var failedFlows: [String] = []

    /// -screenshotMode: no ad slots, no What's New test bench.
    /// -debugTrailerRequireGesture: Details never autoplays its trailer.
    /// Language and region pinned, so TMDB's region-dependent answers
    /// (providers, release dates) don't depend on how the simulator is set.
    private static let baseArguments = ["-debugTrailerRequireGesture", "YES",
                                        "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    private static let tourArguments = ["-screenshotMode", "YES"] + baseArguments

    private func startTour() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["HARNESS_OUT"] != nil || env["HARNESS_RUN"] == "1",
                          "Regression harness: set HARNESS_OUT (see harness/harness-run.sh) or HARNESS_RUN=1")
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = Self.tourArguments
        h = Harness(app: app)
        app.launch()
        h.note("launched \(app.launchArguments.joined(separator: " "))")
    }

    /// Phase 1: a fresh install.
    func testOnboardingTour() throws {
        try startTour()
        flow("onboarding") { try onboarding() }
        h.note("onboarding phase finished")
        reportFailures()
    }

    /// Phase 2: the fixture watchlist.
    func testRegressionTour() throws {
        try startTour()
        flow("launch") { try waitForAppShell() }
        flow("movies") { try movies() }
        flow("provider-browse") { try providerBrowse() }
        flow("movie-night") { try movieNight() }
        flow("series") { try series() }
        flow("search") { try search() }
        flow("watchlist") { try watchlist() }
        flow("details") { try details() }
        flow("settings") { try settings() }
        // Not part of the tour, so only when named: see `peek()`.
        if selectedFlows?.contains("peek") == true {
            flow("peek") { try peek() }
        }
        if selectedFlows?.contains("peek-provider") == true {
            flow("peek-provider") { try peekProvider() }
        }
        if selectedFlows?.contains("peek-movienight") == true {
            flow("peek-movienight") { try peekMovieNight() }
        }
        // Last: it relaunches the app without -screenshotMode.
        flow("whats-new") { try whatsNew() }
        h.note("tour finished")
        reportFailures()
    }

    /// Flows carry on past a failure so the rest of the tour still runs;
    /// the test still fails at the end, so xcodebuild says so too.
    private func reportFailures() {
        if !failedFlows.isEmpty {
            XCTFail("harness flows failed: \(failedFlows.joined(separator: ", ")) (see _run-log.txt)")
        }
    }

    // MARK: - Flow fence

    /// `HARNESS_FLOWS=movies,search` runs only those flows ("launch" and
    /// "onboarding" always run).
    private lazy var selectedFlows: Set<String>? = ProcessInfo.processInfo.environment["HARNESS_FLOWS"]
        .flatMap { $0.isEmpty ? nil : $0 }
        .map { Set($0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }) }

    private func flow(_ name: String, _ body: () throws -> Void) {
        if !["onboarding", "launch"].contains(name), let selectedFlows, !selectedFlows.contains(name) {
            h.note("SKIP flow \(name): not in HARNESS_FLOWS")
            return
        }
        h.note("── flow \(name)")
        do {
            try body()
            h.note("flow \(name): OK")
        } catch {
            h.note("FAILED flow \(name): \(error)")
            failedFlows.append(name)
            h.write(Data((h.fingerprint().joined(separator: "\n") + "\n").utf8), named: "_failed-\(name).txt")
            recover()
        }
    }

    /// Back to a tab root: close whatever is presented, pop every pushed
    /// screen. Relaunches (without reinstalling) if the tab bar still can't
    /// be reached.
    private func recover() {
        for _ in 0 ..< 6 {
            h.dismissInterruptions()
            if tabBarReachable { break }
            if let close = ["Close", "Done", "Cancel", "Not now"].lazy
                .map({ self.app.buttons[$0].firstMatch }).first(where: { $0.exists && $0.isHittable }) {
                close.tap()
            } else if backButton.exists && backButton.isHittable {
                backButton.tap()
            } else {
                dismissSheet()
            }
            h.pause(1.2)
        }
        // Pushed screens leave the tab bar reachable, so pop those too.
        var pops = 0
        while backButton.exists && backButton.isHittable && pops < 6 { backButton.tap(); h.pause(1); pops += 1 }
        if !tabBarReachable {
            h.note("recover: relaunching the app")
            relaunch(arguments: Self.tourArguments)
        }
    }

    private func relaunch(arguments: [String]) {
        app.terminate()
        app.launchArguments = arguments
        app.launch()
        h.note("relaunched \(arguments.joined(separator: " "))")
        h.wait(30) {
            self.h.dismissInterruptions()
            return self.tabBarReachable
        }
    }

    private var tabBarReachable: Bool {
        let movies = tabButton("Movies")
        return movies.exists && movies.isHittable
    }

    private func waitForAppShell() throws {
        // Consent (if the region asks for it) comes first.
        h.wait(45) {
            self.h.dismissInterruptions()
            return self.tabBarReachable
        }
        if app.buttons["Get started"].exists {
            throw FlowFailure(description: "onboarding is showing: the fixture watchlist was not seeded")
        }
        try require(tabButton("Movies"), "tab bar")
    }

    // MARK: - Onboarding

    private func onboarding() throws {
        // Consent (if the region asks for it) comes first, then the gate
        // decides — up to three seconds while it waits on iCloud.
        let getStarted = app.buttons["Get started"]
        h.wait(45) {
            self.h.dismissInterruptions()
            return getStarted.exists
        }
        guard getStarted.exists else {
            if tabBarReachable {
                // Uninstalling doesn't clear it: the app mirrors its
                // watchlist and onboarding flag into the iCloud key-value
                // store, which on a simulator lives outside the app and
                // hands them back to the next install.
                throw FlowFailure(description: "onboarding was not shown: this simulator still holds Watchnow "
                                  + "data in its iCloud key-value store, which survives uninstall; run "
                                  + "harness-run.sh with --erase on a dedicated harness simulator")
            }
            throw FlowFailure(description: "neither onboarding nor the tab bar appeared")
        }
        h.capture("01-onboarding-1-welcome", expecting: [getStarted])
        getStarted.tap()

        // Services, then the two poster steps: each skipped the same way,
        // so the watchlist starts empty and no taste is seeded.
        let skip = app.buttons["Skip"]
        for (index, step) in ["services", "loved", "save"].enumerated() {
            try require(skip, "Skip on the \(step) step")
            h.pause(1) // the push between steps
            h.capture("01-onboarding-\(index + 2)-\(step)", expecting: [skip])
            skip.tap()
        }

        let finish = app.buttons["Go to my watchlist"]
        try require(finish, "Go to my watchlist")
        h.pause(1)
        h.capture("01-onboarding-5-finish", expecting: [finish])
        finish.tap()

        // The notification explainer, offered once after onboarding. "Not
        // now" is both the privacy-preserving answer and the one that keeps
        // it from returning after the first save.
        let notNow = app.buttons["Not now"]
        if notNow.waitForExistence(timeout: 6) {
            h.capture("01-onboarding-6-notification-explainer", expecting: [notNow])
            notNow.tap()
            h.pause(1)
        } else {
            h.note("SKIP notification explainer: not shown")
        }
        try require(tabButton("Watchlist"), "tab bar")
        h.capture("01-onboarding-7-watchlist-empty")
    }

    // MARK: - Movies

    private func movies() throws {
        try openTab("Movies")
        try waitForFeed()
        try pauseHeroOnFirstSlide()
        h.capture("02-movies-1-top")

        // One fixed scroll from the top, before anything has been pushed.
        scrollDown(precise: true)
        h.capture("02-movies-2-scrolled")
    }

    // MARK: - Provider browse

    /// Browse by Streaming → "Explore all of <service>" → the service's
    /// whole catalogue (`ProviderBrowseView`).
    private func providerBrowse() throws {
        try openTab("Movies")
        try waitForFeed()
        guard let banner = reveal(margin: 8, maxDrags: 30, find: {
            self.snapshotElements(where: {
                $0.elementType == .button && $0.label.hasPrefix("Explore all of")
            }).first
        }) else {
            throw FlowFailure(description: "'Explore all of …' banner not found under Browse by Streaming")
        }
        h.note("opening '\(banner.label)'")
        tap(banner)
        try require(backButton, "provider page back button", timeout: 10)
        h.wait(30) { !self.h.isLoading }
        // The service's page opens on a carousel of its own.
        if heroIndicator.waitForExistence(timeout: 10) {
            try pauseHeroOnFirstSlide()
        }
        h.capture("03-provider-1-top")
        scrollDown(precise: true)
        h.capture("03-provider-2-scrolled")
        try back(toTab: "Movies")
    }

    // MARK: - Movie Night

    private func movieNight() throws {
        try openTab("Movies")
        // The banner sits under the hero; the feed may be scrolled from the
        // flows before, so bring it back into view.
        if let banner = reveal(searchDown: false, maxDrags: 40, find: {
            self.snapshotElements(where: { $0.elementType == .button && $0.label.hasPrefix("Movie Night") }).first
        }) {
            tap(banner)
        } else {
            h.note("Movie Night banner not found; relaunching with -MovieNightDemo")
            relaunchForMovieNight()
        }
        try movieNightRounds(capturing: "04-movienight")
    }

    /// `peek` for Movie Night: opened through `-MovieNightDemo`, since the
    /// tour's tap on its banner misses on a screen XCUITest treats as
    /// portrait. Everything after that is XCUITest's own taps.
    private func peekMovieNight() throws {
        relaunchForMovieNight()
        try movieNightRounds(capturing: "peek-movienight")
    }

    /// Setup, both players' swipes (keeping every card), the hand-off and
    /// the match, captured as `<prefix>-1-setup` … `<prefix>-4-match`.
    private func movieNightRounds(capturing prefix: String) throws {
        let findMatch = app.buttons["Find our match"]
        let findPick = app.buttons["Find my pick"]
        h.wait(20) { findMatch.exists || findPick.exists }
        guard findMatch.exists || findPick.exists else {
            throw FlowFailure(description: "Movie Night setup did not appear")
        }
        h.wait(20) { !self.app.staticTexts["Loading your services…"].exists }
        h.capture("\(prefix)-1-setup")
        // Two players (the default): swipe, hand over, swipe, match.
        (findMatch.exists ? findMatch : findPick).tap()

        // The deck is shuffled by the app, so the card on top differs run to
        // run; the screen's chrome is what these captures compare.
        let keep = app.buttons["Keep"]
        h.wait(30) { keep.exists && !self.app.staticTexts["Rounding up tonight's contenders…"].exists }
        guard keep.exists else { throw FlowFailure(description: "Movie Night swipe screen did not appear") }
        h.capture("\(prefix)-2-swipe", expecting: [keep, app.buttons["Pass"]], shuffled: true)

        // Keep every card, for both players, so the night ends on a match.
        let ready = app.buttons["I'm ready"]
        let viewDetails = app.buttons["View details"]
        var handoffCaptured = false
        for _ in 0 ..< 40 {
            if viewDetails.exists { break }
            if ready.exists {
                if !handoffCaptured {
                    h.capture("\(prefix)-3-handoff", expecting: [ready], imageSettle: 1.5)
                    handoffCaptured = true
                }
                ready.tap()
                h.pause(1)
                continue
            }
            if keep.exists && keep.isEnabled && keep.isHittable {
                keep.tap()
                h.pause(0.9) // the fling
            } else {
                h.pause(0.5)
            }
        }
        guard viewDetails.waitForExistence(timeout: 10) else {
            throw FlowFailure(description: "Movie Night match screen did not appear")
        }
        h.capture("\(prefix)-4-match", expecting: [viewDetails], shuffled: true)

        try require(app.buttons["Close"], "Movie Night Close")
        app.buttons["Close"].firstMatch.tap()
        h.wait(5) { self.tabBarReachable }
    }

    private func relaunchForMovieNight() {
        app.terminate()
        app.launchArguments = Self.tourArguments + ["-MovieNightDemo"]
        app.launch()
        h.note("relaunched with -MovieNightDemo")
        // Back to the plain arguments, so a later relaunch doesn't reopen it.
        app.launchArguments = Self.tourArguments
    }

    // MARK: - Series

    private func series() throws {
        try openTab("Series")
        try waitForFeed()
        try pauseHeroOnFirstSlide()
        h.capture("05-series-1-top")
        scrollDown(precise: true)
        h.capture("05-series-2-scrolled")
    }

    // MARK: - Search

    private func search() throws {
        try openTab("Search")
        // "Search" is also the tab's own label; the hero chip is the one
        // above the tab bar.
        let chip = {
            let bottom = self.visibleBounds().maxY
            return self.snapshotElements(where: {
                $0.elementType == .button && $0.label == "Search" && $0.frame.maxY < bottom - 4
            }).first
        }
        guard h.wait(25, until: { chip() != nil }) else { throw FlowFailure(description: "Search hero chip not found") }
        h.wait(25) { !self.h.isLoading }
        h.capture("06-search-1-start")

        // A typed query. The keyboard is dismissed before the capture so the
        // results, not the keyboard's suggestion bar, are what's compared.
        guard let chipFrame = reveal(searchDown: false, maxDrags: 8, find: chip) else {
            throw FlowFailure(description: "Search hero chip not reachable")
        }
        tap(chipFrame)
        let field = app.textFields["Movies, TV series, actors"].firstMatch
        try require(field, "search field")
        h.pause(0.8)
        field.typeText("dune")
        h.pause(1.5) // the debounce
        h.wait(20) { !self.h.isLoading }
        field.typeText("\n")
        h.pause(1)
        h.capture("06-search-2-results")

        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap(); h.pause(1) }
    }

    // MARK: - Watchlist

    private func watchlist() throws {
        try openTab("Watchlist")
        try chooseWatchlistLayout("Grid")
        try require(anyWatchlistItem, "fixture titles in the watchlist", timeout: 15)
        settleAtTop()
        h.capture("07-watchlist-1-grid")

        // The options menu (layout palette, sort, filter), open.
        let options = app.buttons["View options"].firstMatch
        try require(options, "View options")
        options.tap()
        try require(app.buttons["Browse"].firstMatch, "Browse in View options", timeout: 5)
        h.capture("07-watchlist-2-view-options", imageSettle: 1)
        dismissMenu()

        // The folder menu on the navigation title, open, then a folder.
        try openFolderMenu()
        h.capture("07-watchlist-3-folder-menu", imageSettle: 1)
        try tapMenuItem("Family")
        h.wait(8) { self.folderTitle("Family") != nil }
        settleAtTop()
        h.capture("07-watchlist-4-folder-family")
        try openFolderMenu()
        try tapMenuItem("All Titles")
        h.wait(8) { self.folderTitle("Watchlist") != nil }

        // A service pill.
        guard let netflix = reveal(searchDown: false, maxDrags: 6, find: {
            self.snapshotElements(where: { $0.elementType == .button && $0.label == "Netflix" }).first
        }) else {
            throw FlowFailure(description: "no Netflix pill in the service filter bar")
        }
        tap(netflix)
        h.pause(1)
        settleAtTop()
        h.capture("07-watchlist-5-provider-netflix")
        if let all = snapshotElements(where: { $0.elementType == .button && $0.label == "All" }).first {
            tap(all)
            h.pause(1)
        }

        // Browse: shelves.
        try chooseWatchlistLayout("Browse")
        settleAtTop()
        h.capture("07-watchlist-6-browse")
        scrollDown(precise: true)
        h.capture("07-watchlist-7-browse-scrolled")
        scrollUp(0.8)
        try chooseWatchlistLayout("Grid")
    }

    private func chooseWatchlistLayout(_ option: String) throws {
        let menu = app.buttons["View options"].firstMatch
        try require(menu, "View options")
        if let value = menu.value as? String, value.hasPrefix(option) {
            h.note("watchlist layout already \(option)")
            return
        }
        menu.tap()
        // The palette names its items after their symbols where it can:
        // Grid's square.grid.2x2.fill reads as "Large Grid".
        let labels = option == "Grid" ? ["Grid", "Large Grid"] : [option]
        let choice = app.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        try require(choice, "\(option) in View options", timeout: 5)
        choice.tap()
        h.pause(1.2)
        // The palette leaves the menu up on some systems.
        if choice.exists && !menu.isHittable { dismissMenu() }
    }

    /// The navigation title, which carries the folder menu: "Watchlist" or
    /// the folder on screen.
    private func folderTitle(_ name: String) -> XCUIElementSnapshotFrame? {
        snapshotElements(where: {
            ($0.elementType == .button || $0.elementType == .staticText) && $0.label == name
                && $0.frame.minY < 140 && $0.frame.height < 60
        }).first
    }

    private func openFolderMenu() throws {
        let navTitle = app.navigationBars.buttons.matching(
            NSPredicate(format: "label IN %@", ["Watchlist", "Family", "Date Night"])).firstMatch
        if navTitle.exists && navTitle.isHittable {
            navTitle.tap()
        } else if let title = folderTitle("Watchlist") ?? folderTitle("Family") ?? folderTitle("Date Night") {
            tap(title)
        } else {
            throw FlowFailure(description: "watchlist navigation title (folder menu) not found")
        }
        try require(app.buttons["All Titles"].firstMatch, "folder menu", timeout: 5)
        h.pause(0.6)
    }

    private func tapMenuItem(_ label: String) throws {
        let item = app.buttons[label].firstMatch
        try require(item, "menu item \(label)", timeout: 5)
        item.tap()
        h.pause(1.2)
    }

    /// Closes an open menu by tapping outside it, near the bottom of the
    /// content area where no menu reaches.
    private func dismissMenu() {
        let window = windowFrame
        tapPoint(CGPoint(x: window.midX, y: window.maxY - 140))
        h.pause(0.8)
    }

    /// Any watchlist cover. Its accessible summary ("<title>, Movie, 2026,
    /// rated 7.8, …") sits on the cell's container, not on the button.
    private var anyWatchlistItem: XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS ', Movie, ' OR label CONTAINS ', Series, '")).firstMatch
    }

    // MARK: - Details (fixture titles, from the watchlist)

    private func details() throws {
        try openTab("Watchlist")
        try chooseWatchlistLayout("Grid")

        // A movie, with the cast "See all" sheet.
        try openWatchlistItem(named: "The Shawshank Redemption")
        try captureDetails("08-details-movie")
        try openCastSheet(prefix: "08-details-movie-cast-sheet")
        try back(toTab: "Watchlist")

        // A series, with the seasons browser.
        try openWatchlistItem(named: "The Lord of the Rings: The Rings of Power")
        try captureDetails("08-details-series")
        if let seasons = reveal(margin: 60, maxDrags: 20, find: {
            self.snapshotElements(where: {
                $0.elementType == .button && ($0.label.hasPrefix("Seasons") || $0.label.hasPrefix("See all"))
                    && $0.label.localizedCaseInsensitiveContains("season")
            }).first
        }) {
            tap(seasons)
            h.pause(1.5)
            h.capture("08-details-series-seasons-sheet")
            dismissSheet()
        } else {
            h.note("SKIP seasons sheet: no Seasons row found")
        }
        try back(toTab: "Watchlist")
    }

    /// Opens whichever watchlist title is first on screen and captures its
    /// details, without scrolling. For a quick look at a layout on a new
    /// device or pose: on iPhone Duo's inner display held in landscape,
    /// XCUITest still treats the screen as portrait, and the tour's drags go
    /// the wrong way.
    private func peek() throws {
        try openTab("Watchlist")
        try chooseWatchlistLayout("Grid")
        guard let cell = snapshotElements(where: {
            ($0.elementType == .button || $0.elementType == .other) && $0.label.contains(",")
                && $0.frame.minY > 120 && $0.frame.height > 100
        }).first else {
            throw FlowFailure(description: "no watchlist title on screen")
        }
        h.note("peeking at '\(cell.label.prefix(60))'")
        // XCUITest's own tap, not `tap(_:)`: that converts the frame to a
        // screen point as if the screen were portrait.
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", cell.label))
            .firstMatch.tap()
        h.pause(4)
        h.capture("peek-details")
    }

    /// `peek` for a streaming service's page: XCUITest's own tap on the
    /// Movies feed's "Explore all of …" banner, which scrolls the feed to it
    /// where the tour's drags can't.
    private func peekProvider() throws {
        try openTab("Movies")
        try waitForFeed()
        let banner = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Explore all of")).firstMatch
        guard banner.waitForExistence(timeout: 10) else {
            throw FlowFailure(description: "'Explore all of …' banner not found")
        }
        h.note("peeking at '\(banner.label)'")
        banner.tap()
        h.pause(6)
        h.capture("peek-provider")
    }

    private func openWatchlistItem(named title: String) throws {
        guard let cell = reveal(margin: 8, maxDrags: 20, find: {
            self.snapshotElements(where: {
                ($0.elementType == .button || $0.elementType == .other) && $0.label.hasPrefix(title + ",")
            }).first
        }) else {
            throw FlowFailure(description: "'\(title)' not found in the watchlist")
        }
        h.note("opening watchlist item '\(cell.label.prefix(60))'")
        tap(cell)
    }

    // MARK: - Settings

    private func settings() throws {
        try openTab("Watchlist")
        let gear = app.buttons["Settings"].firstMatch
        try require(gear, "Settings gear")
        gear.tap()
        let done = app.buttons["Done"].firstMatch
        try require(done, "Settings Done")
        h.capture("09-settings-1-top", expecting: [done])
        scrollDown(precise: true)
        h.capture("09-settings-2-scrolled")
        done.tap()
        h.pause(1)
    }

    // MARK: - What's New

    /// "While You Were Away", through the DEBUG test bench in the Watchlist
    /// toolbar — which `-screenshotMode` hides, so this relaunches without
    /// it. The bench files fabricated changes for the first watchlist titles
    /// through the real store and presents them through the real pipeline.
    private func whatsNew() throws {
        relaunch(arguments: Self.baseArguments)
        try openTab("Watchlist")
        let bench = app.buttons["What's New Testing"].firstMatch
        try require(bench, "What's New test bench (hammer)")
        bench.tap()
        let scenario = app.buttons["Multiple Changes"].firstMatch
        try require(scenario, "Multiple Changes scenario")
        scenario.tap()
        // The bench reports at the foot of its form once the changes are
        // filed (it fetches artwork first).
        let filedLine = {
            self.snapshotElements(where: { $0.elementType == .staticText && $0.label.hasPrefix("Filed") }).first
        }
        var filed: XCUIElementSnapshotFrame?
        for _ in 0 ..< 8 where filed == nil {
            filed = reveal(maxDrags: 6, find: filedLine)
            if filed == nil { h.pause(2) }
        }
        guard let filed else { throw FlowFailure(description: "the bench never reported the scenario filed") }
        h.note("bench: \(filed.label.prefix(80))")
        guard let show = reveal(searchDown: false, maxDrags: 10, find: {
            self.snapshotElements(where: { $0.elementType == .button && $0.label == "Show What's New" }).first
        }) else {
            throw FlowFailure(description: "Show What's New not found")
        }
        tap(show)
        let done = app.buttons["Done"].firstMatch
        try require(done, "What's New Done", timeout: 15)
        h.pause(1)
        h.capture("10-whatsnew-1-briefing", expecting: [done])
        done.tap()
        h.pause(1)
        relaunch(arguments: Self.tourArguments)
    }

    // MARK: - Details helpers

    /// Details is loaded once its primary action row is there and the
    /// skeleton has gone.
    private var detailsSaveButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Watch Later", "Saved"])).firstMatch
    }

    private func captureDetails(_ prefix: String) throws {
        try require(detailsSaveButton, "Details action row (\(prefix))", timeout: 30)
        h.capture("\(prefix)-top", expecting: [detailsSaveButton])
        scrollDown(precise: true)
        h.capture("\(prefix)-scrolled")
    }

    /// The cast "See all" sheet: a vertical `ScrollView` presented from
    /// Details, captured at rest.
    private func openCastSheet(prefix: String) throws {
        guard let castHeader = reveal(margin: 200, maxDrags: 30, find: {
            self.snapshotElements(where: { $0.elementType == .staticText && $0.label == "Cast" }).first
        }) else {
            throw FlowFailure(description: "Cast section not found")
        }
        guard let seeAll = snapshotElements(where: {
            $0.elementType == .button && $0.label.hasPrefix("See all")
                && abs($0.frame.midY - castHeader.frame.midY) < 24
        }).first else {
            throw FlowFailure(description: "no See all beside Cast")
        }
        tap(seeAll)
        // No Close on a phone (`SheetCloseButton` is wide-screen only), so
        // the sheet's navigation bar title is what says it is up.
        let title = app.navigationBars["Cast"].firstMatch
        try require(title, "cast sheet")
        h.pause(1)
        h.capture(prefix, expecting: [title])
        dismissSheet()
        guard tabBarReachable else { throw FlowFailure(description: "cast sheet would not close") }
    }

    /// Closes the sheet on top: its Close/Done if it has one, otherwise the
    /// system pull-down. A sheet hides the tab bar from accessibility, so
    /// the tab bar coming back is what says it has gone. The pull-down is
    /// tried a few ways — from high on the sheet, from its top edge, as a
    /// swipe — because which one a given sheet answers depends on what its
    /// content does with a downward drag; the log says which one worked.
    private func dismissSheet() {
        let window = windowFrame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func pull(fromY y: CGFloat) {
            origin.withOffset(CGVector(dx: window.midX, dy: y))
                .press(forDuration: 0.05,
                       thenDragTo: origin.withOffset(CGVector(dx: window.midX, dy: window.maxY - 4)),
                       withVelocity: XCUIGestureVelocity(1500), thenHoldForDuration: 0)
        }
        let strategies: [(String, () -> Void)] = [
            ("pull from 10% down", { pull(fromY: window.height * 0.1) }),
            ("pull from the sheet's top edge", {
                let top = self.snapshotElements(where: {
                    $0.elementType == .other && abs($0.frame.minX) < 1 && abs($0.frame.width - window.width) < 1
                        && $0.frame.minY > 10 && $0.frame.minY < 160 && $0.frame.height > window.height * 0.6
                }).map(\.frame.minY).min() ?? window.height * 0.05
                pull(fromY: top + 6)
            }),
            ("swipe down", { self.app.windows.firstMatch.swipeDown(velocity: .fast) }),
            ("pull from 30% down", { pull(fromY: window.height * 0.3) }),
        ]
        if tabBarReachable { return }
        if let button = ["Close", "Done"].lazy.map({ self.app.buttons[$0].firstMatch })
            .first(where: { $0.exists && $0.isHittable }) {
            button.tap()
            h.pause(1.5)
            if tabBarReachable { return }
        }
        for (name, attempt) in strategies {
            attempt()
            h.pause(1.5)
            if tabBarReachable { h.note("sheet closed: \(name)"); return }
        }
        h.note("WARNING sheet still up after every way of closing it")
    }

    // MARK: - Navigation helpers

    private func tabButton(_ label: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[label]
        return inBar.exists ? inBar : app.buttons[label].firstMatch
    }

    private func openTab(_ label: String) throws {
        let tab = tabButton(label)
        try require(tab, "\(label) tab")
        tab.tap()
        h.pause(1)
    }

    /// The system back button of the top-most pushed screen (UIKit gives
    /// it the identifier "BackButton"; its label is the previous title).
    private var backButton: XCUIElement {
        app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Back'")).firstMatch
    }

    /// Pops one screen. `toTab` names the tab whose root should then be on
    /// screen (nil: don't check); `toDetails` expects another Details page.
    private func back(toTab tab: String? = nil, toDetails: Bool = false) throws {
        try require(backButton, "back button", timeout: 5)
        backButton.tap()
        h.pause(1.2)
        if toDetails {
            try require(detailsSaveButton, "previous Details page", timeout: 10)
        } else if let tab {
            if !h.wait(8, until: { self.tabBarReachable && !self.backButton.exists }) {
                throw FlowFailure(description: "did not return to the \(tab) root")
            }
        }
    }

    private func waitForFeed() throws {
        let pause = app.buttons.matching(NSPredicate(format: "label IN %@", ["Pause slideshow", "Play slideshow"])).firstMatch
        try require(pause, "feed hero (slideshow control)", timeout: 40)
        h.wait(30) { !self.h.isLoading }
    }

    /// Stops the hero's auto-advance and brings it back to slide 1, so how
    /// long the feed took to load doesn't decide which slide is captured.
    private func pauseHeroOnFirstSlide() throws {
        let pause = app.buttons["Pause slideshow"].firstMatch
        if pause.exists { pause.tap(); h.pause(0.8) }
        for _ in 0 ..< 10 {
            guard let (index, _) = heroPosition(), index > 1 else { break }
            let indicator = heroIndicator.frame
            let y = indicator.minY - 120
            dragPoints(from: CGPoint(x: 60, y: y), to: CGPoint(x: windowFrame.width - 30, y: y))
            h.pause(1)
        }
        if let (index, count) = heroPosition() {
            h.note("hero paused on slide \(index) of \(count)")
            if index != 1 { throw FlowFailure(description: "hero stuck on slide \(index)") }
        }
    }

    private var heroIndicator: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Slide '")).firstMatch
    }

    /// "Slide 2 of 5" → (2, 5).
    private func heroPosition() -> (Int, Int)? {
        guard heroIndicator.exists else { return nil }
        let numbers = heroIndicator.label.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        return numbers.count >= 2 ? (numbers[0], numbers[1]) : nil
    }

    // MARK: - Finding things

    struct XCUIElementSnapshotFrame {
        let type: XCUIElement.ElementType
        let label: String
        let frame: CGRect
    }

    private func snapshotElements(where predicate: (any XCUIElementSnapshot) -> Bool) -> [XCUIElementSnapshotFrame] {
        guard let root = try? app.snapshot() else { return [] }
        var found: [XCUIElementSnapshotFrame] = []
        func walk(_ node: any XCUIElementSnapshot) {
            if predicate(node) { found.append(.init(type: node.elementType, label: node.label, frame: node.frame)) }
            node.children.forEach(walk)
        }
        walk(root)
        return found
    }

    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 20) throws {
        if element.waitForExistence(timeout: timeout) { return }
        h.dismissInterruptions()
        if element.waitForExistence(timeout: 3) { return }
        throw FlowFailure(description: "\(what) not found")
    }

    // MARK: - Geometry and gestures

    private var windowFrame: CGRect { app.windows.firstMatch.frame }

    /// The part of the window content can be read in: below the
    /// navigation bar, above the tab bar (where there are any).
    private func visibleBounds() -> CGRect {
        let window = windowFrame
        let bars = snapshotElements(where: { $0.elementType == .navigationBar || $0.elementType == .tabBar })
        let top = bars.filter { $0.type == .navigationBar && $0.frame.minY < 150 && $0.frame.height < 120 }
            .map(\.frame.maxY).max() ?? window.minY + 50
        let bottom = bars.filter { $0.type == .tabBar && $0.frame.minY > window.midY }
            .map(\.frame.minY).min() ?? window.maxY - 40
        return CGRect(x: window.minX, y: top, width: window.width, height: max(0, bottom - top))
    }

    /// Scrolls in fixed steps until `find` returns something that sits in
    /// the visible bounds with `margin` points to spare below it. Scrolls
    /// back if it has gone past the top; otherwise keeps searching in
    /// `searchDown`'s direction. Each reversal halves the step, so a `List`
    /// whose rows re-measure as they come back (and jump) can't make it
    /// oscillate. Gives up at `maxDrags` or at the end of the content.
    private func reveal(margin: CGFloat = 0, searchDown: Bool = true, maxDrags: Int = 25,
                        find: () -> XCUIElementSnapshotFrame?) -> XCUIElementSnapshotFrame? {
        let bounds = visibleBounds()
        var lastFingerprint: [String] = []
        var step: CGFloat = 0.3
        var lastDirection: Bool?   // true = down
        func move(down: Bool) {
            if let lastDirection, lastDirection != down { step = max(0.08, step / 2) }
            lastDirection = down
            down ? scrollDown(step) : scrollUp(step)
        }
        var lastFound: CGRect?
        for _ in 0 ... maxDrags {
            if let found = find() {
                // The last move didn't shift it: the content can't scroll
                // further that way. Take it if any of it is on screen.
                if found.frame == lastFound {
                    return found.frame.intersects(bounds) ? found : nil
                }
                lastFound = found.frame
                let needed = min(found.frame.height + margin, bounds.height * 0.85)
                if found.frame.minY < bounds.minY {
                    move(down: false)
                } else if found.frame.minY + needed > bounds.maxY {
                    // Close enough once the steps are fine and it's at least on screen.
                    if step <= 0.08, found.frame.maxY <= bounds.maxY { return found }
                    move(down: true)
                } else {
                    return found
                }
            } else {
                lastFound = nil
                let current = h.fingerprint()
                if current == lastFingerprint { return nil } // end of content
                lastFingerprint = current
                searchDown ? scrollDown(0.4) : scrollUp(0.4)
            }
        }
        return nil
    }

    /// A scroll that moves the content by a fixed distance: a drag that
    /// holds still before lifting, so there is no fling.
    ///
    /// The scroll view only starts tracking once the finger has moved past
    /// its touch slop, and where in the synthesized event stream that
    /// happens decides the last few points of the offset — up to ~14 pt at
    /// the speed searching scrolls use. A capture that follows a scroll is
    /// only comparable if that is down to a point or two, so `precise`
    /// drags slowly. A slow drag that starts on a button can end as a tap on
    /// it (seen on the cast grid), so it starts at the trailing edge, at
    /// the first height no button covers.
    private func scrollDown(_ fraction: CGFloat = 0.45, precise: Bool = false) {
        verticalDrag(by: -fraction, precise: precise)
    }

    private func scrollUp(_ fraction: CGFloat = 0.45, precise: Bool = false) {
        verticalDrag(by: fraction, precise: precise)
    }

    /// Back to exactly the top: two long drags past it, so the content
    /// rubber-bands and comes to rest at offset zero however far down it
    /// was. A layout switch or a tap can leave a scroll view half a point
    /// off the top, which shows up as every frame moving.
    private func settleAtTop() {
        scrollUp(0.6)
        scrollUp(0.6)
        h.pause(0.6)
    }

    /// `delta` is a fraction of the window height; negative scrolls down.
    private func verticalDrag(by delta: CGFloat, precise: Bool) {
        let window = windowFrame
        let x = window.maxX - 10
        var startY = window.minY + window.height * (delta < 0 ? 0.75 : 0.25)
        if precise {
            let buttons = snapshotElements(where: { $0.elementType == .button }).map { $0.frame.insetBy(dx: -4, dy: -4) }
            let candidates = stride(from: 0, through: 120, by: 8).flatMap { [startY + $0, startY - $0] }
            if let free = candidates.first(where: { y in !buttons.contains { $0.contains(CGPoint(x: x, y: y)) } }) {
                startY = free
            } else {
                h.note("WARNING no button-free start for a precise scroll; starting on a control")
            }
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: x, dy: startY))
            .press(forDuration: 0.05,
                   thenDragTo: origin.withOffset(CGVector(dx: x, dy: startY + delta * window.height)),
                   withVelocity: XCUIGestureVelocity(precise ? 200 : 700), thenHoldForDuration: 0.5)
        h.pause(0.6)
    }

    private func dragPoints(from: CGPoint, to: CGPoint) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: from.x, dy: from.y))
            .press(forDuration: 0.05,
                   thenDragTo: origin.withOffset(CGVector(dx: to.x, dy: to.y)),
                   withVelocity: XCUIGestureVelocity(900), thenHoldForDuration: 0.2)
    }

    private func tapPoint(_ point: CGPoint) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
    }

    /// Taps the middle of the part of `element` that is on screen.
    private func tap(_ element: XCUIElementSnapshotFrame) {
        let visible = element.frame.intersection(visibleBounds())
        let target = visible.isNull || visible.isEmpty ? element.frame : visible
        tapPoint(CGPoint(x: target.midX, y: target.midY))
        h.pause(1)
    }
}
