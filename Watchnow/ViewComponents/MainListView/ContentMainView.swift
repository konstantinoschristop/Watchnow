//
//  ContentMainView.swift
//  Watchnow
//
//  Created by k.christopoulos on 28/9/25.
//

import SwiftUI

/// Stable TMDB genre ID → English name map (movies + TV combined).
/// Lives outside `ContentMainView` because Swift doesn't allow static
/// stored properties in generic types. Module-internal so `ListSection`
/// (and any future consumer) can resolve genre IDs without duplicating
/// the table.
///
/// A key space, not a label: `TasteProfile` persists tallies keyed by these
/// names, and Movie Coach and What's New match genres on them, so they must
/// not change with the app's language. Show `GenreNames` instead.
let tmdbGenreNames: [Int: String] = [
    28: "Action",     12: "Adventure",   16: "Animation",   35: "Comedy",
    80: "Crime",      99: "Documentary", 18: "Drama",     10751: "Family",
    14: "Fantasy",    36: "History",     27: "Horror",     9648: "Mystery",
 10749: "Romance",   878: "Sci-Fi",      53: "Thriller",  10752: "War",
    37: "Western",10759: "Action",    10765: "Sci-Fi",   10768: "War",
 10762: "Kids",   10763: "News",      10764: "Reality",  10766: "Soap"
]

/// Genre names bundled with the app, for the moment before TMDB's own list
/// has ever loaded. Every screen shows `GenreNames`, which is TMDB's names.
let bundledGenreNames: [Int: String] = [
    28:    String(localized: "Action", comment: "Genre"),
    12:    String(localized: "Adventure", comment: "Genre"),
    16:    String(localized: "Animation", comment: "Genre"),
    35:    String(localized: "Comedy", comment: "Genre"),
    80:    String(localized: "Crime", comment: "Genre"),
    99:    String(localized: "Documentary", comment: "Genre"),
    18:    String(localized: "Drama", comment: "Genre"),
    10751: String(localized: "Family", comment: "Genre"),
    14:    String(localized: "Fantasy", comment: "Genre"),
    36:    String(localized: "History", comment: "Genre"),
    27:    String(localized: "Horror", comment: "Genre"),
    9648:  String(localized: "Mystery", comment: "Genre"),
    10749: String(localized: "Romance", comment: "Genre"),
    878:   String(localized: "Sci-Fi", comment: "Genre"),
    53:    String(localized: "Thriller", comment: "Genre"),
    10752: String(localized: "War", comment: "Genre"),
    37:    String(localized: "Western", comment: "Genre"),
    10759: String(localized: "Action", comment: "Genre"),
    10765: String(localized: "Sci-Fi", comment: "Genre"),
    10768: String(localized: "War", comment: "Genre"),
    10762: String(localized: "Kids", comment: "Genre"),
    10763: String(localized: "News", comment: "Genre"),
    10764: String(localized: "Reality", comment: "Genre"),
    10766: String(localized: "Soap", comment: "Genre: soap opera"),
    10402: String(localized: "Music", comment: "Genre"),
    10770: String(localized: "TV Movie", comment: "Genre: a film made for television"),
]

/// Zoom-transition source ID for a card. The title's ID alone is not
/// enough: every row in the feed shares one namespace, and the same title
/// often sits in two rows at once (Hot Right Now and Most Watched, say).
/// Given two sources with one ID, the zoom picks either — often the card in
/// the other row — so the ID also carries the row the card was tapped in.
/// Outside the feed `section` is nil.
struct CardTransitionID: Hashable {
    let resultID: Int
    let section: ViewSections?

    init(_ result: Result, in section: ViewSections? = nil) {
        resultID = result.id ?? 0
        self.section = section
    }
}

struct ContentMainView<VM: BaseContentViewModel>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject var viewModel: VM
    @Namespace private var namespace

    let sections: [ViewSections]

    /// The card the user tapped, driving `navigationDestination` below.
    @State private var cardSelection: CardSelection?
    /// One namespace for every card in the feed and the details screen they
    /// open, so the zoom transition can match source to destination.
    @Namespace private var cardNamespace

    /// A tapped card. Carries its section with it: the feed mixes movie and
    /// TV sections, so the details screen needs the screen type, and the
    /// zoom needs the section to find the card that was actually tapped.
    struct CardSelection: Identifiable, Hashable {
        let result: Result
        let section: ViewSections
        var id: Int { result.id ?? 0 }
        var screenType: ScreenTypes { section.screenType }
        var transitionID: CardTransitionID { CardTransitionID(result, in: section) }
    }

    /// The streaming service whose "See all" the user tapped.
    @State private var browsedProvider: ProviderSelection?

    /// A service, and whether the tab it was opened from is Movies or Series
    /// — the catalogue starts on the same one.
    struct ProviderSelection: Hashable {
        let provider: WatchProvider
        let screenType: ScreenTypes
    }

    /// The hero is (mostly) on screen, under the status bar and title.
    @State private var heroInView = true

    private var showsHeroUnderBars: Bool {
        heroInView && viewModel.featuredResult != nil
    }

    /// Currently active genre filter. nil = "All" (no filter).
    @State private var selectedGenreID: Int? = nil

    /// Drives the Movie Night full-screen cover (Movies tab only).
    @State private var movieNightPresented = false

    // MARK: - Screen-type helpers

    private var isMovieTab: Bool {
        sections.allSatisfy { $0.screenType == .movie }
    }

    /// Accent tint that matches the tab's section headers.
    private var tint: Color { isMovieTab ? .accentColor : .purple }

    /// Genre shortlist for this tab. IDs are stable TMDB genre IDs.
    private var popularGenres: [PopularGenre] {
        isMovieTab ? PopularGenre.movies : PopularGenre.series
    }

    // MARK: - Body

    var body: some View {
        // Measured out here, where the safe area still applies, as on the
        // details screen: on iPhone Duo the bars sit in a column down the
        // side, and the hero runs under it while the rows keep clear of it.
        GeometryReader { screen in
        let sideColumn = SideColumnInsets(screen.safeAreaInsets)
        Group {
            if viewModel.apiError && !viewModel.finishedLoadingContent {
                ContentUnavailableView {
                    Label("Couldn't load content", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Check your connection and try again.")
                } actions: {
                    Button("Retry") {
                        Task { await viewModel.loadContent(resetFirst: true) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if !viewModel.finishedLoadingContent {
                // Shimmer skeleton — shown until all 4 sections have loaded.
                ScrollView(showsIndicators: false) {
                    SkeletonContentView(sections: sections)
                }
                .transition(.opacity)
            } else {
                // `List`, not `ScrollView` + `LazyVStack`.
                //
                // `LazyVStack` builds rows lazily but never tears them down:
                // every section scrolled past stays live in the view graph and
                // is re-evaluated on every frame forever after. A Time Profiler
                // trace of this feed put ~42% of main-thread scroll time in
                // AttributeGraph updates with no single hot spot — the shape of
                // a graph that is simply too big. `List` is backed by
                // UICollectionView and actually recycles, so off-screen sections
                // leave the graph.
                GeometryReader { container in
                List {
                    if let results = viewModel.featuredResult {
                        MenuFeaturedView(results: results,
                                         overlayContent: { result in overlayContent(for: result) },
                                         screenType: isMovieTab ? .movie : .tv,
                                         containerHeight: container.size.height,
                                         sideColumn: sideColumn)
                            .onScrollVisibilityChange(threshold: 0.3) { heroInView = $0 }
                            .feedRow()
                    }

                    genreFilterBar
                        // Same reason: a horizontal ScrollView has no intrinsic
                        // height to give the row.
                        .fixedSize(horizontal: false, vertical: true)
                        .sideColumnPadding(sideColumn)
                        .feedRow()

                    // Movie Night entry point — Movies tab only (the feature
                    // is movies-only for now). Sits high in the feed, under
                    // the genre chips, so it's the first thing after the hero.
                    if isMovieTab {
                        MovieNightBanner { movieNightPresented = true }
                            .sideColumnPadding(sideColumn)
                            .feedRow()
                    }

                    ForEach(sections, id: \.self) { section in
                        sectionView(for: section)
                            .sideColumnPadding(sideColumn)
                            .feedRow()
                            .padding(.top, 6)
                    }

                    // Subtle inline banner — sits below all content sections,
                    // takes up no space until a creative loads.
                    InlineBannerSection()
                        .padding(.top, 4)
                        .sideColumnPadding(sideColumn)
                        .feedRow()
                }
                // On iPhone Duo the list runs under the side column so the
                // hero can fill the screen edge to edge; every other row pads
                // itself back out of it. No column, no change.
                .ignoresSafeArea(edges: sideColumn.edges)
                // Cards are `Button`s, not `NavigationLink`s: a link inside a
                // `List` row draws a system disclosure chevron beside every
                // card. The push happens here instead.
                .navigationDestination(item: $cardSelection) { selection in
                    let model = ContentDetailsModel(screenType: selection.screenType,
                                                    result: selection.result)
                    ContentDetailsView(detailsViewModel: ContentDetailsViewModel(model: model))
                        .navigationTransition(.zoom(sourceID: selection.transitionID, in: cardNamespace))
                }
                .navigationDestination(item: $browsedProvider) { browse in
                    ProviderBrowseView(providers: viewModel.providers ?? [],
                                       provider: browse.provider,
                                       screenType: browse.screenType,
                                       region: viewModel.currentRegion)
                }
                .listStyle(.plain)
                .scrollIndicators(.hidden)
                .scrollContentBackground(.hidden)
                // The hero runs up under the status bar and the tab's title
                // and shades them itself. While it's there, the bars' soft
                // edge effect would only frost the artwork — a band across
                // the top of the picture, stretching with it when pulled. It
                // comes back once the hero has scrolled away and the feed is
                // passing under the bars instead.
                .modifier(TopScrollEdgeEffectHidden(hidden: showsHeroUnderBars))
                .toolbarBackground(showsHeroUnderBars ? .hidden : .automatic, for: .navigationBar)
                // The title and status bar sit on the hero's dark scrim, so
                // they're set light, as the details screen's buttons are,
                // until the hero has gone and the page is behind them.
                .toolbarColorScheme(showsHeroUnderBars ? .dark : nil, for: .navigationBar)
                // Rows are content, not table cells: no implicit minimum
                // height, so a section that collapses to nothing takes no room.
                .environment(\.defaultMinListRowHeight, 0)
                .animation(reduceMotion ? nil : .easeInOut(duration: AppMotion.standard), value: selectedGenreID)
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: AppMotion.emphasis), value: viewModel.finishedLoadingContent)
        .ignoresSafeArea(edges: .top)
        }
        .onLoad { Task { await viewModel.loadContent(resetFirst: true) } }
        // The user's services lead the streaming chip bar. Settings, where
        // they change them, is a sheet over this view, and iCloud can change
        // them from another device; either way, re-sort when they do.
        .onReceive(NotificationCenter.default.publisher(for: StreamingPreferences.didChange)) { _ in
            viewModel.subscriptionsChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: CloudSync.didMergeRemoteChanges)) { _ in
            viewModel.subscriptionsChanged()
        }
        #if DEBUG
        // Opens the first streaming service's page once the feed has its
        // services, when launched with `-ProviderBrowseDemo` (e.g. `simctl
        // launch … --args -ProviderBrowseDemo`), as `-MovieNightDemo` opens
        // Movie Night: a way onto that page for a device or pose UI tests
        // can't drive. Inert without the argument.
        .onChange(of: viewModel.providers?.first?.provider_id) { _, firstID in
            guard CommandLine.arguments.contains("-ProviderBrowseDemo"), isMovieTab,
                  firstID != nil, browsedProvider == nil,
                  let first = viewModel.providers?.first else { return }
            browsedProvider = ProviderSelection(provider: first, screenType: .movie)
        }
        #endif
        .toolbarTitleDisplayMode(.inlineLarge)
        .fullScreenCover(isPresented: $movieNightPresented) {
            MovieNightView()
        }
    }

    /// One feed section. Lifted out of the feed body so the container can be
    /// a `List` without burying the branch inside a row builder.
    @ViewBuilder
    private func sectionView(for section: ViewSections) -> some View {
        // Streaming-services has a different data shape (providers + selected
        // results, not the standard section list) so it goes through its own
        // branch and consumes the view model directly.
        if section.isStreamingServicesSection,
           let providers = viewModel.providers, !providers.isEmpty {
            StreamingServicesSection(viewModel: viewModel,
                                     viewSection: section,
                                     namespace: cardNamespace,
                                     onSelect: { select($0, in: section) },
                                     onExploreAll: { provider in
                                         browsedProvider = ProviderSelection(provider: provider,
                                                                             screenType: section.screenType)
                                     })
        } else if let results = filteredResults(for: section) {
            if section.isTopView {
                TopView(results: results,
                        viewTitle: section.title,
                        screenType: section.screenType,
                        viewModel: viewModel,
                        viewSection: section,
                        namespace: cardNamespace,
                        onSelect: { select($0, in: section) })
            } else if section.isListSection {
                ListSection(results: results,
                            screenType: section.screenType,
                            viewSection: section,
                            viewModel: viewModel)
            } else if section.isTopTenSection {
                // Hidden — results need review before re-enabling.
                EmptyView()
            } else {
                BottomView(results: results,
                           viewTitle: section.title(hasServices: viewModel.rowsUseServices),
                           screenType: section.screenType,
                           viewModel: viewModel,
                           viewSection: section,
                           adSlot: adSlot(for: section),
                           namespace: cardNamespace,
                           onSelect: { select($0, in: section) })
            }
        }
    }

    /// Records the tapped card so `navigationDestination` can push details.
    private func select(_ result: Result, in section: ViewSections) {
        cardSelection = CardSelection(result: result, section: section)
    }

    // MARK: - Genre filter bar

    private var genreFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // "All" chip — clears the filter
                GenreChip(name: String(localized: "All", comment: "Genre filter chip that clears the filter"),
                          isSelected: selectedGenreID == nil,
                          tint: tint) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.75)) {
                        selectedGenreID = nil
                    }
                }

                ForEach(popularGenres) { genre in
                    GenreChip(name: genre.name,
                              isSelected: selectedGenreID == genre.id,
                              tint: tint) {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.75)) {
                            // Tapping the active chip toggles it off (back to All)
                            selectedGenreID = selectedGenreID == genre.id ? nil : genre.id
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        // One haptic per selection change. Hosted on the container so
        // we don't fire N times for the N chips that all see their
        // `isSelected` flip during a single user tap.
        .sensoryFeedback(.selection, trigger: selectedGenreID)
    }

    // MARK: - Filtered results

    /// Returns the results for `section`, filtered by `selectedGenreID` when set.
    /// Returns nil when the filtered list is empty so the section hides itself.
    private func filteredResults(for section: ViewSections) -> [Result]? {
        let raw: [Result]?
        switch section {
        case .trendingMovies, .trendingSeries:    raw = viewModel.trending?.result.results
        case .upcomingMovies, .airingTodaySeries: raw = viewModel.special?.result.results
        case .latestMovies,   .latestSeries:      raw = viewModel.latest?.result.results
        case .topRatedMovies, .topRatedSeries:    raw = viewModel.topRated?.result.results
        case .newOnServicesMovies, .comingToDigitalMovies, .premieresSoonSeries, .limitedSeries:
            raw = viewModel.rows[section]?.result.results
        // Streaming-services renders providers, not results — caller
        // handles it via its own branch in the dispatcher and never
        // reaches this point. Returning nil keeps the switch exhaustive
        // without inviting accidental use as a results source.
        case .streamingServicesMovies, .streamingServicesSeries: raw = nil
        }

        // Too few to be worth a row — judged before any genre filter, which
        // narrows a row the user chose to narrow, not one that's thin.
        guard let raw, raw.count >= section.minimumCount else { return nil }
        guard let genreID = selectedGenreID else { return raw }

        let filtered = raw.filter { $0.genre_ids?.contains(genreID) == true }
        return filtered.isEmpty ? nil : filtered
    }

    /// Where to slot the native ad card. Limited to one prominent row per
    /// tab — the one that took Most Watched's place — after the 3rd poster,
    /// so it reads as part of the scroll without peppering ad requests
    /// across every row.
    private func adSlot(for section: ViewSections) -> Int? {
        switch section {
        case .newOnServicesMovies, .premieresSoonSeries: return 3
        case .topRatedMovies, .topRatedSeries: return 3
        default: return nil
        }
    }
}

// MARK: - Genre chip

/// Neutral when not selected, accent fill when selected. The `tint`
/// parameter is kept for source-compatibility with callers but ignored —
/// the chip palette is global so the screen reads as one design system,
/// not a per-tab one.
///
/// On iOS 26+ the capsule is rendered with the system liquid-glass
/// material: `.regular` (frosted) when idle, `.regular.tinted()` (accent-
/// washed glass) when selected. This replaces the opaque fill + stroke
/// with a translucent, depth-aware surface that reacts to the content
/// behind it. Pre-iOS 26 devices keep the existing solid-fill style.
private struct GenreChip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let name: String
    let isSelected: Bool
    let tint: Color   // unused — see note above
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            chipLabel
        }
        .buttonStyle(.plain)
        .scaleEffect(isSelected ? 1.03 : 1.0)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.68), value: isSelected)
    }

    // Glass is intentionally omitted here — genre chips sit inside the
    // main vertical scroll view and re-compositing glass on every scroll
    // frame causes measurable lag. Static glass surfaces (hero pills,
    // page indicator, action buttons) are fine; interactive chips in a
    // scrolling container are not.
    private var chipLabel: some View {
        Text(name)
            .appFont(13, weight: .semibold, relativeTo: .footnote)
            .foregroundStyle(isSelected ? .white : .secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background {
                Capsule()
                    .fill(isSelected ? Color.accentColor : Color(.tertiarySystemFill))
            }
            .overlay {
                if !isSelected {
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
            }
    }
}

// MARK: - Movie Night banner

/// Prominent entry point to the Movie Night flow, shown near the top of the
/// Movies feed: an accent-filled card with the popcorn mark, a one-line pitch
/// and a chevron, tappable across its whole surface.
private struct MovieNightBanner: View {
    let action: () -> Void

    /// Drives the diagonal shine sweep across the card.
    @State private var shimmer: CGFloat = -1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                iconBadge
                copy
                Spacer(minLength: 8)
                // The card fan is decoration. At accessibility text sizes it
                // was squeezing the pitch into a two-character column
                // ("Movi / e"), and a headline that has to be decoded is a
                // worse outcome than a missing flourish. Copy wins.
                if !typeSize.isAccessibilitySize {
                    miniDeck
                }
            }
            .padding(16)
            .background { gradient }
            .overlay { shine }
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.hero, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AppRadius.hero, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .shadow(color: Color.accentColor.opacity(0.45), radius: 16, y: 8)
        }
        .buttonStyle(PressableCardStyle())
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 10)
        .onAppear {
            // A banner that sweeps forever on the home screen is exactly the
            // kind of perpetual decoration Reduce Motion asks us to stop. The
            // banner still reads as a banner without it.
            guard !reduceMotion else { return }
            withAnimation(reduceMotion ? nil : .linear(duration: 3.6).repeatForever(autoreverses: false)) {
                shimmer = 1
            }
        }
    }

    // MARK: - Pieces

    private var iconBadge: some View {
        ZStack {
            Circle().fill(.white.opacity(0.20))
            Circle().strokeBorder(.white.opacity(0.30), lineWidth: 0.5)
            Image(systemName: "popcorn.fill")
                .appFont(23, weight: .semibold, relativeTo: .title2)
                .foregroundStyle(.white)
        }
        .frame(width: 52, height: 52)
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Movie Night")
                    .appFont(18, weight: .heavy, relativeTo: .title3)
                    // One line, always. This is the banner's name — breaking
                    // it mid-word is the one outcome worse than shrinking it.
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("NEW")
                    .appFont(10, weight: .heavy, relativeTo: .caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.28)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
            }
            .foregroundStyle(.white)

            // Room for a third line: English takes two, but every
            // translation runs longer, and so does larger text.
            Text("Can't decide? Swipe to find tonight's pick.")
                .appFont(13, weight: .medium, relativeTo: .footnote)
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
    }

    /// A little swipe-card stack with a heart — a visual nod to the
    /// swipe-to-match mechanic the banner opens into.
    private var miniDeck: some View {
        ZStack {
            miniCard(rotation: -14, dx: -11, fill: .white.opacity(0.22))
            miniCard(rotation: 9,  dx: 9,  fill: .white.opacity(0.34))
            miniCard(rotation: -2, dx: 0,  fill: .white)
                .overlay {
                    Image(systemName: "heart.fill")
                        .appFont(13, weight: .bold, relativeTo: .footnote)
                        .foregroundStyle(Color.accentColor)
                }
        }
        .frame(width: 56, height: 58)
    }

    private func miniCard(rotation: Double, dx: CGFloat, fill: Color) -> some View {
        RoundedRectangle(cornerRadius: AppRadius.small, style: .continuous)
            .fill(fill)
            .frame(width: 32, height: 46)
            .rotationEffect(.degrees(rotation))
            .offset(x: dx)
    }

    private var gradient: some View {
        ZStack {
            // Accent hue only — a light→dark sweep gives depth without
            // introducing an off-brand colour.
            LinearGradient(
                colors: [Color.accentColor.mix(with: .white, by: 0.12),
                         Color.accentColor.mix(with: .black, by: 0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // Soft light source in the top-left for depth.
            RadialGradient(
                colors: [.white.opacity(0.28), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 170
            )
        }
    }

    /// Diagonal highlight band that sweeps across the card.
    private var shine: some View {
        GeometryReader { geo in
            let w = geo.size.width
            LinearGradient(
                colors: [.clear, .white.opacity(0.12), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: w * 0.28)
            .rotationEffect(.degrees(22))
            // Wider travel than the card → the band spends longer off-screen,
            // so the wave reads as an occasional gentle glint, not a constant
            // sweep.
            .offset(x: shimmer * w * 1.8)
            .blendMode(.plusLighter)
        }
        .allowsHitTesting(false)
    }
}

/// Gentle press-scale used by tappable card surfaces.
private struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            // Press feedback stays on under Reduce Motion, deliberately. A
            // `ButtonStyle` can't read `@Environment`, but more importantly
            // this is a 0.3s scale confined to the control the finger is
            // already on — it's tactile response, not motion the setting is
            // asking us to remove. Apple's own controls behave the same way.
            .animation(AppMotion.springSnappy, value: configuration.isPressed)
    }
}

// MARK: - Popular genres

/// Hardcoded shortlists using stable TMDB genre IDs.
/// These are the genres that appear most frequently across trending/popular
/// lists and give the most useful filter signal with just a single tap.
struct PopularGenre: Identifiable {
    let id: Int
    @MainActor var name: String { GenreNames.shared.name(for: id) ?? "" }

    static let movies: [PopularGenre] = [28, 35, 18, 27, 878].map(PopularGenre.init)

    static let series: [PopularGenre] = [10759, 18, 35, 80, 10765].map(PopularGenre.init)
}

// MARK: - Overlay content (home-screen carousel hero)

extension ContentMainView {

    /// One hero slide's copy: where it ranks in the trending row it comes
    /// from, then the shared title, meta and genres.
    func overlayContent(for content: Result) -> some View {
        let rank = viewModel.featuredResult?.firstIndex(of: content)
        return HeroSlideCopy(result: content, screenType: isMovieTab ? .movie : .tv) {
            if let rank {
                HeroRankKicker(rank: rank + 1, label: heroKicker, isSeries: !isMovieTab)
            }
        }
    }

    /// The hero's kicker: the trending row's own name, since that's what the
    /// slides are — "Hot Right Now" on Movies, "Binge-Worthy Today" on Series.
    private var heroKicker: String {
        (isMovieTab ? ViewSections.trendingMovies : ViewSections.trendingSeries).cleanTitle
    }
}
