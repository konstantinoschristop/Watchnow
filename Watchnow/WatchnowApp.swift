//
//  WatchnowApp.swift
//  Watchnow
//

import SwiftUI
import GoogleMobileAds
import UserMessagingPlatform
import UserNotifications

@main
struct WatchnowApp: App {

    init() {
        // Start the SDK immediately and unconditionally. Per Google's docs,
        // start() should be called at app launch regardless of consent —
        // consent only governs whether ads are personalised, not whether
        // the SDK runs at all. Coupling start() to the consent completion
        // (as the previous version did) means a stalled consent flow blocks
        // ads forever.
        MobileAds.shared.start(completionHandler: nil)

        // Allow notification banners to display while the app is in the
        // foreground — required for the debug-preview button to be useful
        // and improves the UX for real reminders that fire while the user
        // happens to have the app open.
        UNUserNotificationCenter.current().delegate = NotificationCenterDelegate.shared

        // Keep the Friday reminder at 20:00 local when the clock or timezone
        // changes under a running app.
        WeeklyMovieNightReminder.startObservingClockChanges()

        // Begin mirroring the watchlist / folders / Movie Night prefs to
        // iCloud and reconcile with any data already in the user's account.
        CloudSync.start()

        // Must happen before launch finishes, so it lives here rather than
        // in a `.task`. iOS traps on an identifier that isn't declared in
        // `BGTaskSchedulerPermittedIdentifiers`, so this and Info.plist have
        // to agree.
        BackgroundRefresh.register()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .task {
                    // Run consent flow once the UI is on screen so we have
                    // a guaranteed root view controller for the form.
                    await Self.requestConsent()

                    // Strictly afterwards. Two modals racing for the first
                    // second of a fresh install is a bad first impression,
                    // and consent is the one with a legal claim on going
                    // first — it governs whether the ads already shipping
                    // may be personalised.
                    await OnboardingCoordinator.shared.evaluate()
                }
                .task {
                    // Top up the keyword cache for saved titles so Movie
                    // Coach can reason about themes. Waits a couple of
                    // seconds so the home screens' own requests go first,
                    // and costs zero requests once the watchlist is fully
                    // enriched.
                    await KeywordEnricher.enrichWatchlist()
                }
                .task {
                    // TMDB's genre names for every screen; cached, so this
                    // only refreshes them.
                    await GenreNames.shared.refresh()
                }
        }
    }

    // MARK: - Consent flow

    /// Requests consent info and presents the GDPR consent form if required.
    /// Runs after the UI is on screen so the form has a valid presenter.
    @MainActor
    private static func requestConsent() async {
        let parameters = RequestParameters()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            ConsentInformation.shared.requestConsentInfoUpdate(with: parameters) { _ in
                // `windows` and `isKeyWindow` are @MainActor-isolated, so the
                // key-path syntax doesn't compile inside this nonisolated
                // ObjC callback even though the enclosing function is
                // @MainActor. Hop onto the main actor explicitly.
                Task { @MainActor in
                    guard
                        let rootVC = UIApplication.shared.connectedScenes
                            .compactMap({ $0 as? UIWindowScene })
                            .flatMap({ $0.windows })
                            .first(where: { $0.isKeyWindow })?
                            .rootViewController
                    else {
                        continuation.resume()
                        return
                    }

                    ConsentForm.loadAndPresentIfRequired(from: rootVC) { _ in
                        continuation.resume()
                    }
                }
            }
        }
    }
}
