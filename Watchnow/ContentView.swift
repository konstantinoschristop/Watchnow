//
//  ContentView.swift
//  Watchnow
//
//  Created by k.christopoulos on 31/7/21.
//

import SwiftUI

/// Turns the app into the build an App Store capture should show.
///
/// Debug builds carry two things the shipping app does not: ad slots filled
/// with Google's "Test mode" placeholders, and the What's New test bench in
/// the Watchlist toolbar. Both would be visible in a screenshot. Requesting
/// live ad inventory from a simulator to dodge the first would count as
/// invalid traffic, so the slots are suppressed instead.
///
/// Read from `UserDefaults`, so the argument domain satisfies it — launching
/// with `-screenshotMode YES` turns it on for that run only and leaves
/// nothing persisted. Compiles away to `false` in Release, where neither
/// affordance exists in the first place.
enum ScreenshotMode {
    static var isOn: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "screenshotMode")
        #else
        false
        #endif
    }
}

/// The tabs' view models, made once and kept for the app's lifetime without
/// `ContentView` observing them. Held as four `@StateObject`s, every publish
/// from any of them — a search keystroke, a feed page landing, a provider
/// row loading — re-rendered the whole tab view, every other tab with it.
/// Each tab's own view observes its model; this holder publishes nothing,
/// so the root no longer re-renders for theirs.
@MainActor
private final class TabModels: ObservableObject {
    let movies = MoviesViewModel(model: MoviesModel())
    let series = SeriesViewModel(model: SeriesModel())
    let search = SearchViewModel(model: SearchModel())
    let watchlist = WatchlistViewModel(model: WatchlistModel())
}

struct ContentView: View {

    @StateObject private var tabs = TabModels()
    private var moviesViewModel: MoviesViewModel { tabs.movies }
    private var seriesViewModel: SeriesViewModel { tabs.series }
    private var searchViewModel: SearchViewModel { tabs.search }
    private var watchlistViewModel: WatchlistViewModel { tabs.watchlist }
    @StateObject private var router = DeepLinkRouter.shared
    /// Shared (like the router) so the DEBUG test bench can drive the same
    /// instance this view presents from.
    @ObservedObject private var whatsNew = WhatsNewViewModel.shared
    /// Shared for the same reason as the router: the save that triggers the
    /// explainer happens on a details screen or a list row, and the sheet
    /// that explains it belongs to the app's root.
    @ObservedObject private var notificationPermission = NotificationPermission.shared
    @ObservedObject private var onboarding = OnboardingCoordinator.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: AppTab = .movies
    @State private var settingsPresented = false
    @State private var moviesDeepLinkResult: Result?
    @State private var seriesDeepLinkResult: Result?
    #if DEBUG
    @State private var whatsNewDebugPresented = false
    #endif

    /// Opens straight into Movie Night when the app is launched with
    /// `-MovieNightDemo` (e.g. `simctl launch … --args -MovieNightDemo`).
    /// Inert without the argument, so it never affects a normal launch.
    /// Also what the Friday reminder presents: it is the same Movie Night
    /// cover, so there is still exactly one entry point from the root.
    @State private var movieNightDemo = CommandLine.arguments.contains("-MovieNightDemo")

    enum AppTab: Hashable {
        case movies, series, search, watchlist
    }

    // Switching tabs is the system's own crossfade, deliberately. Each tab's
    // content used to slide in from the side it was reached from — see the
    // deleted `TabSwitchMotion` — which read as motion for its own sake on a
    // screen the user visits dozens of times a session. Onboarding is where
    // this app spends its motion budget; the tabs are somewhere to work.
    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Movies", systemImage: "film", value: AppTab.movies) {
                moviesTabContent
            }
            Tab("Series", systemImage: "tv.inset.filled", value: AppTab.series) {
                seriesTabContent
            }
            Tab("Search", systemImage: "magnifyingglass.circle", value: AppTab.search, role: .search) {
                searchTabContent
            }
            Tab("Watchlist", systemImage: "list.bullet.circle.fill", value: AppTab.watchlist) {
                watchlistTabContent
            }
        }
        .onChange(of: selectedTab) { previous, _ in
            // The tap still answers. Feedback is not a transition.
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()

            // Leaving Search returns it to its start screen. See
            // `SearchViewModel.endSearchSession()` for why this is observed
            // here rather than in the search view itself.
            if previous == .search { searchViewModel.endSearchSession() }
        }
        .onChange(of: router.pending) { _, pending in
            applyDeepLink(pending)
        }
        // The Friday reminder. Consumed on appear as well as on change: a
        // tap that cold-launches the app sets the flag before this view
        // exists, and `onChange` never fires for a value that was already
        // there. Held back while onboarding is up, then picked up when it
        // closes.
        .onChange(of: router.movieNightRequested) { _, _ in openRequestedMovieNight() }
        .onChange(of: onboarding.isPresented) { _, _ in openRequestedMovieNight() }
        .onAppear { openRequestedMovieNight() }
        .fullScreenCover(isPresented: $movieNightDemo) {
            MovieNightView()
        }
        .fullScreenCover(isPresented: $onboarding.isPresented) {
            OnboardingView(onFinish: finishOnboarding)
        }
        // Shown only while the gate is waiting on iCloud, so a second device
        // restoring its watchlist reads as care rather than as a hang.
        .overlay(alignment: .bottom) {
            if onboarding.isRestoring { restoringCaption }
        }
        // "While You Were Away": evaluated on launch and on each return to
        // the foreground. The view model owns every decision — this view
        // just hosts the sheet.
        .sheet(isPresented: $whatsNew.isPresented, onDismiss: { whatsNew.briefingDismissed() }) {
            WhatsNewView(vm: whatsNew)
        }
        // The pre-permission explainer, offered once, after the first save.
        // Hosted here rather than on the details screen so it survives the
        // user navigating away in the moment between saving and deciding.
        .sheet(isPresented: $notificationPermission.explainerPresented) {
            NotificationExplainerView(
                onAllow: { Task { await notificationPermission.acceptExplainer() } },
                onDecline: { notificationPermission.declineExplainer() }
            )
        }
        .sheet(isPresented: $settingsPresented) {
            SettingsView()
        }
        .task {
            // Before anything can trigger a review prompt: this is what
            // makes "never in the first session" knowable.
            ReviewRequestManager.recordLaunch()

            // Order matters: the briefing check drives the watchlist sync,
            // and the alert plan is only as good as what that sync learned.
            await whatsNew.checkOnLaunch()
            await BackgroundRefresh.runForegroundPass()
            await WeeklyMovieNightReminder.reconcile()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await whatsNew.checkOnLaunch()
                    await BackgroundRefresh.runForegroundPass()
                    await WeeklyMovieNightReminder.reconcile()
                }
            }
        }
    }

    private var restoringCaption: some View {
        HStack(spacing: 7) {
            ProgressView().controlSize(.small)
            Text("Restoring your watchlist…")
                .appFont(13, relativeTo: .footnote)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 90)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }

    /// Onboarding is over. Land on the watchlist it just filled — the three
    /// covers are the whole payoff — and only then ask iOS for permission to
    /// send anything.
    private func finishOnboarding() {
        onboarding.finish()
        selectedTab = .watchlist
        Task { await NotificationPermission.shared.offerAfterOnboarding() }
    }

    // MARK: - Deeplink handling

    /// Presents Movie Night for a tapped Friday reminder: the tab it belongs
    /// to underneath, any sheet out of the way, then the existing cover.
    private func openRequestedMovieNight() {
        guard router.movieNightRequested, !onboarding.isPresented else { return }
        router.movieNightRequested = false

        selectedTab = .movies
        let sheetWasUp = settingsPresented || whatsNew.isPresented
        settingsPresented = false
        whatsNew.isPresented = false

        Task { @MainActor in
            // A cover can't be raised in the same turn a sheet is dismissed.
            if sheetWasUp { try? await Task.sleep(for: .milliseconds(450)) }
            movieNightDemo = true
        }
    }

    private func applyDeepLink(_ deeplink: DeepLink?) {
        guard let deeplink else { return }

        // Select the tab first and push on the next turn of the runloop.
        //
        // Doing both in one update asks SwiftUI to switch to a tab whose
        // `NavigationStack` may not be on screen yet *and* push onto it
        // simultaneously, which is where the push can be dropped or the
        // destination's `.task` torn down as that tab's tree is rebuilt.
        // Splitting them lets the stack exist before it is asked to carry
        // anything. Reached from notification taps as well as What's New,
        // so it is worth being boring about.
        selectedTab = deeplink.mediaType == .movie ? .movies : .series

        // Consume — clear the router so the same deeplink doesn't re-fire
        // on a subsequent state change.
        router.pending = nil

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            switch deeplink.mediaType {
            case .movie:
                moviesDeepLinkResult = Result.stub(id: deeplink.id, mediaType: "movie")
            case .tv:
                seriesDeepLinkResult = Result.stub(id: deeplink.id, mediaType: "tv")
            }
        }
    }
}

extension ContentView {
    
    private var moviesTabContent: some View {
        NavigationStack {
            MoviesView(moviesViewModel: moviesViewModel)
                .background(Color(.background))
                .navigationTitle("Movies")
                .navigationDestination(item: $moviesDeepLinkResult) { result in
                    detailsDestination(for: result, screenType: .movie)
                }
        }
        .modifier(SoftScrollEdgeEffectStyleModifier())
    }

    private var seriesTabContent: some View {
        NavigationStack {
            SeriesView(seriesViewModel: seriesViewModel)
                .background(Color(.background))
                .navigationTitle("Series")
                .navigationDestination(item: $seriesDeepLinkResult) { result in
                    detailsDestination(for: result, screenType: .tv)
                }
        }
        .modifier(SoftScrollEdgeEffectStyleModifier())
    }

    @ViewBuilder
    private func detailsDestination(for result: Result, screenType: ScreenTypes) -> some View {
        let model = ContentDetailsModel(screenType: screenType, result: result)
        let vm = ContentDetailsViewModel(model: model)
        ContentDetailsView(detailsViewModel: vm)
    }

    private var searchTabContent: some View {
        NavigationStack {
            SearchView(viewModel: searchViewModel)
                .background(Color(.background))
                .navigationTitle("Search")
        }
        .modifier(SoftScrollEdgeEffectStyleModifier())
    }

    private var watchlistTabContent: some View {
        NavigationStack {
            WatchlistView(watchlistViewModel: watchlistViewModel,
                          onBrowse: { selectedTab = .movies })
                // Re-run only for its own changes — see `WatchlistView: Equatable`.
                .equatable()
                .background(Color(.background))
                // No title here: the watchlist names itself — "Watchlist",
                // or the folder on screen — and hangs its folder menu on it.
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            settingsPresented = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Settings")
                    }
                }
            #if DEBUG
                // Dev-only test bench for the What's New briefing; the
                // whole affordance compiles away in Release.
                .toolbar {
                    if !ScreenshotMode.isOn {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                whatsNewDebugPresented = true
                            } label: {
                                Image(systemName: "hammer.circle")
                            }
                            .accessibilityLabel(Text(verbatim: "What's New Testing"))
                        }
                    }
                }
                .sheet(isPresented: $whatsNewDebugPresented) {
                    WhatsNewDebugView()
                }
            #endif
        }
        .modifier(SoftScrollEdgeEffectStyleModifier())
    }
}
