//
//  WatchlistFilterTests.swift
//  WatchnowTests
//
//  The watchlist's filtering, sorting and Browse shelves — the pure half,
//  `WatchlistFilter` and `WatchlistFiltering`, fed hand-built titles and a
//  hand-built context. No storage, no network, no views.
//

import XCTest
@testable import Watchnow

final class WatchlistFilterTests: XCTestCase {

    // MARK: - Fixtures

    private let netflix = SavedProvider(id: 8, name: "Netflix", logoPath: "/netflix.png")
    private let appleTV = SavedProvider(id: 350, name: "Apple TV", logoPath: "/appletv.png")
    private let disney = SavedProvider(id: 337, name: "Disney Plus", logoPath: "/disney.png")
    private let appleStore = SavedProvider(id: 2, name: "Apple TV Store", logoPath: nil, kind: .rent)

    private let family = UUID()
    private let dateNight = UUID()

    /// A saved title the way the watchlist stores one.
    private func title(_ id: Int,
                       _ type: String = "movie",
                       name: String? = nil,
                       released: String? = nil,
                       score: Double? = nil,
                       votes: Int? = nil) -> Result {
        var result = Result.stub(id: id, mediaType: type)
        if type == "tv" {
            result.name = name ?? "Series \(id)"
            result.first_air_date = released
        } else {
            result.title = name ?? "Movie \(id)"
            result.release_date = released
        }
        result.vote_average = score
        result.vote_count = votes
        return result
    }

    private func context(providers: [Int: SavedProvider] = [:],
                         watched: Set<Int> = [],
                         folders: [Int: UUID] = [:]) -> WatchlistFilterContext {
        WatchlistFilterContext(
            providers: Dictionary(uniqueKeysWithValues: providers.map { (String($0.key), $0.value) }),
            watchedIDs: watched,
            membership: Dictionary(uniqueKeysWithValues: folders.map { (String($0.key), $0.value) }))
    }

    private func ids(_ results: [Result]) -> [Int] {
        results.compactMap(\.id)
    }

    // MARK: - Matching

    func testEmptyFilterKeepsEverythingInOrder() {
        let items = [title(3), title(2), title(1)]
        let filtered = WatchlistFiltering.apply(WatchlistFilter(), to: items, in: context())
        XCTAssertEqual(ids(filtered), [3, 2, 1])
    }

    func testProviderFilterMatchesMoviesAndSeriesAlike() {
        let items = [title(1), title(2, "tv"), title(3), title(4, "tv")]
        let ctx = context(providers: [1: netflix, 2: netflix, 3: appleTV])
        var filter = WatchlistFilter()
        filter.selectProvider(8)

        XCTAssertEqual(ids(WatchlistFiltering.apply(filter, to: items, in: ctx)), [1, 2])
    }

    func testProviderBarReplacesAndTogglesBackToAll() {
        var filter = WatchlistFilter()

        filter.selectProvider(8)
        XCTAssertEqual(filter.provider, 8)

        filter.selectProvider(350)
        XCTAssertEqual(filter.provider, 350, "Picking another service replaces the first")

        filter.selectProvider(350)
        XCTAssertNil(filter.provider, "Picking the selected service again shows everything")

        filter.selectProvider(8)
        filter.selectProvider(nil)
        XCTAssertNil(filter.provider)
    }

    func testShowFilter() {
        // Saved by a build that didn't stamp `media_type`: a name and no
        // title is a series.
        var legacySeries = Result.stub(id: 9, mediaType: "tv")
        legacySeries.media_type = nil
        legacySeries.name = "Old Save"

        let items = [title(1), title(2, "tv"), title(3), legacySeries]
        let ctx = context(watched: [2])
        var filter = WatchlistFilter()

        let expected: [WatchlistShowFilter: [Int]] = [
            .all: [1, 2, 3, 9],
            .toWatch: [1, 3, 9],
            .watched: [2],
            .movies: [1, 3],
            .series: [2, 9]
        ]
        for show in WatchlistShowFilter.allCases {
            filter.show = show
            XCTAssertEqual(ids(WatchlistFiltering.apply(filter, to: items, in: ctx)), expected[show], "\(show)")
        }
    }

    /// Service, folder and show each narrow what the others leave.
    func testChoicesCombine() {
        let items = [title(1), title(2, "tv"), title(3, "tv"), title(4, "tv")]
        let ctx = context(providers: [1: netflix, 2: netflix, 3: appleTV, 4: netflix],
                          watched: [4],
                          folders: [1: family, 2: family, 3: family, 4: family])
        var filter = WatchlistFilter()
        filter.folder = family
        filter.provider = 8
        filter.show = .toWatch

        XCTAssertEqual(ids(WatchlistFiltering.apply(filter, to: items, in: ctx)), [1, 2])

        filter.show = .series
        XCTAssertEqual(ids(WatchlistFiltering.apply(filter, to: items, in: ctx)), [2, 4])
    }

    func testFoldersFilterIndependentlyOfServices() {
        let items = [title(1), title(2), title(3), title(4)]
        let ctx = context(providers: [1: netflix, 2: netflix, 3: appleTV],
                          folders: [1: family, 3: family, 4: dateNight])
        var filter = WatchlistFilter()

        filter.folder = family
        XCTAssertEqual(ids(WatchlistFiltering.apply(filter, to: items, in: ctx)), [1, 3])

        filter.selectProvider(8)
        XCTAssertEqual(ids(WatchlistFiltering.apply(filter, to: items, in: ctx)), [1])
        XCTAssertEqual(filter.folder, family, "A service narrows within the folder; it doesn't replace it")

        filter.selectProvider(nil)
        XCTAssertEqual(ids(WatchlistFiltering.apply(filter, to: items, in: ctx)), [1, 3])
    }

    func testClearingResetsEverything() {
        var filter = WatchlistFilter(provider: 8, folder: family, show: .watched)
        XCTAssertFalse(filter.isEmpty)
        filter = WatchlistFilter()
        XCTAssertTrue(filter.isEmpty)
    }

    // MARK: - Sorting

    func testRecentlyAddedKeepsStorageOrder() {
        let items = [title(3), title(1), title(2)]
        XCTAssertEqual(ids(WatchlistFiltering.sorted(items, by: .recentlyAdded)), [3, 1, 2])
    }

    func testReleaseDateIsNewestFirstWithUndatedLast() {
        let items = [title(1, released: "2010-05-01"), title(2, released: nil),
                     title(3, "tv", released: "2023-02-14"), title(4, released: ""),
                     title(5, released: "1999-12-31")]
        XCTAssertEqual(ids(WatchlistFiltering.sorted(items, by: .releaseDate)), [3, 1, 5, 2, 4])
    }

    func testRatingIsBestFirstWithUnratedLast() {
        let items = [title(1, score: 7.1), title(2, score: 0), title(3, score: 8.4),
                     title(4, score: nil), title(5, score: 6.0)]
        XCTAssertEqual(ids(WatchlistFiltering.sorted(items, by: .rating)), [3, 1, 5, 2, 4])
    }

    func testTitleSort() {
        let items = [title(1, name: "zodiac"), title(2, "tv", name: "Andor"),
                     title(3, name: "Évasion"), title(4, name: "Blade Runner 2049"),
                     title(5, name: "Blade Runner")]
        XCTAssertEqual(ids(WatchlistFiltering.sorted(items, by: .title)), [2, 5, 4, 3, 1])
    }

    func testTiesKeepTheIncomingOrder() {
        let items = [title(1, score: 7.5), title(2, score: 7.5), title(3, score: 7.5)]
        XCTAssertEqual(ids(WatchlistFiltering.sorted(items, by: .rating)), [1, 2, 3])
    }

    // MARK: - Provider bar

    func testTheUsersServicesComeFirst() {
        let items = [title(1), title(2), title(3), title(4)]
        let ctx = context(providers: [1: netflix, 2: netflix, 3: netflix, 4: disney])

        let options = WatchlistFiltering.providerOptions(in: items, filter: WatchlistFilter(),
                                                         context: ctx, subscribed: [337])
        XCTAssertEqual(options.map(\.id), [337, 8])
    }

    func testRentalStorefrontsComeAfterSubscriptions() {
        let items = [title(1), title(2), title(3), title(4)]
        let ctx = context(providers: [1: appleStore, 2: appleStore, 3: appleStore, 4: disney])

        let options = WatchlistFiltering.providerOptions(in: items, filter: WatchlistFilter(),
                                                         context: ctx, subscribed: [])
        XCTAssertEqual(options.map(\.id), [337, 2], "Disney+ first despite fewer titles")
    }

    /// Every pill leads somewhere: only services the titles in view are on.
    func testPillsFollowTheFolderAndShowFilter() {
        let items = [title(1), title(2, "tv"), title(3, "tv")]
        let ctx = context(providers: [1: netflix, 2: disney, 3: appleTV],
                          folders: [1: family, 2: family])
        var filter = WatchlistFilter()

        filter.folder = family
        XCTAssertEqual(Set(WatchlistFiltering.providerOptions(in: items, filter: filter, context: ctx, subscribed: []).map(\.id)),
                       [8, 337])

        filter.show = .series
        XCTAssertEqual(WatchlistFiltering.providerOptions(in: items, filter: filter, context: ctx, subscribed: []).map(\.id),
                       [337])
    }

    /// The picked service stays offered — lit, and undoable — even where
    /// nothing in view streams on it any more.
    func testThePickedServiceIsAlwaysOffered() {
        let items = [title(1), title(2)]
        let ctx = context(providers: [1: netflix, 2: disney], folders: [2: family])
        var filter = WatchlistFilter()
        filter.provider = 8
        filter.folder = family

        XCTAssertEqual(Set(WatchlistFiltering.providerOptions(in: items, filter: filter, context: ctx, subscribed: []).map(\.id)),
                       [8, 337])
    }

    // MARK: - Release days

    func testReleaseDayFallsBackAndIgnoresBlanks() {
        var movie = title(1, released: "")
        XCTAssertNil(movie.releaseDay)
        movie.first_air_date = "2019-04-01"
        XCTAssertEqual(movie.releaseDay, "2019-04-01")
        XCTAssertNil(title(2, released: "TBA").releaseDay)
        XCTAssertNil(title(3, score: 0).tmdbScore)
    }

    // MARK: - Browse

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    private var today: Date {
        DateComponents(calendar: calendar, year: 2026, month: 12, day: 5).date ?? Date()
    }

    private func shelves(_ items: [Result],
                         _ ctx: WatchlistFilterContext,
                         subscribed: Set<Int> = []) -> [WatchlistBrowseSection.Kind: [Int]] {
        let sections = WatchlistFiltering.browseSections(from: items, context: ctx, subscribed: subscribed,
                                                         today: today, calendar: calendar)
        XCTAssertFalse(sections.contains { $0.items.isEmpty }, "A shelf is never drawn empty")
        return Dictionary(uniqueKeysWithValues: sections.map { ($0.kind, ids($0.items)) })
    }

    func testEmptyListHasNoShelves() {
        XCTAssertTrue(WatchlistFiltering.browseSections(from: [], context: context(), subscribed: []).isEmpty)
    }

    func testAvailableShelfIsSubscriptionsOnTheUsersServices() {
        let items = [title(1), title(2), title(3), title(4)]
        let ctx = context(providers: [1: netflix, 2: disney, 3: appleStore, 4: netflix], watched: [4])

        let result = shelves(items, ctx, subscribed: [8])
        XCTAssertEqual(result[.availableOnServices], [1], "Not Disney+ (not theirs), not a rental, not watched")
        XCTAssertNil(result[.streamingNow])
    }

    func testWithoutKnownServicesTheShelfCoversAnySubscription() {
        let items = [title(1), title(2), title(3)]
        let ctx = context(providers: [1: netflix, 2: disney, 3: appleStore])

        let result = shelves(items, ctx)
        XCTAssertEqual(result[.streamingNow], [1, 2])
        XCTAssertNil(result[.availableOnServices])
    }

    func testAvailableShelfGroupsByService() {
        let items = [title(1), title(2), title(3), title(4)]
        let ctx = context(providers: [1: disney, 2: netflix, 3: disney, 4: netflix])

        // Netflix ranks ahead of Disney+ in the catalogue; newest-saved
        // first within each.
        XCTAssertEqual(shelves(items, ctx, subscribed: [8, 337])[.availableOnServices], [2, 4, 1, 3])
    }

    /// The first two shelves are about what to watch; Recently Added is a
    /// record of saving and keeps watched titles too.
    func testWatchedTitlesOnlyAppearInRecentlyAdded() {
        let items = [title(1, released: "2027-01-01"), title(2), title(3)]
        let ctx = context(providers: [2: netflix], watched: [1, 2])

        let result = shelves(items, ctx, subscribed: [8])
        XCTAssertNil(result[.availableOnServices])
        XCTAssertNil(result[.comingSoon])
        XCTAssertEqual(result[.recentlyAdded], [1, 2, 3])
    }

    func testUnreleasedTitlesAreComingSoonSoonestFirst() {
        let items = [title(1, released: "2027-03-01"),
                     title(2, "tv", released: "2026-12-20"),
                     title(3, released: "2026-12-05")]   // out today

        let result = shelves(items, context())
        XCTAssertEqual(result[.comingSoon], [2, 1])
        XCTAssertEqual(result[.recentlyAdded], [3], "Recently Added skips the Coming Soon shelf above it")
    }

    func testStreamingTitlesAreNotComingSoon() {
        let items = [title(1, "tv", released: "2027-01-01")]
        let result = shelves(items, context(providers: [1: netflix]), subscribed: [8])
        XCTAssertEqual(result[.availableOnServices], [1])
        XCTAssertNil(result[.comingSoon])
    }

    func testOnlyTheThreeShelvesInThatOrder() {
        let items = [title(1), title(2, released: "2027-01-01"), title(3)]
        let ctx = context(providers: [1: netflix])

        let sections = WatchlistFiltering.browseSections(from: items, context: ctx, subscribed: [8],
                                                         today: today, calendar: calendar)
        XCTAssertEqual(sections.map(\.kind), [.availableOnServices, .comingSoon, .recentlyAdded])
    }

    func testRecentlyAddedSkipsWhatTheShelfAboveShows() {
        // Five titles, all on the user's service: they fill the first shelf,
        // and Recently Added — directly below it — has nothing new to lead
        // with, so it isn't drawn rather than repeating it.
        let items = (1...5).map { title($0) }
        let ctx = context(providers: Dictionary(uniqueKeysWithValues: (1...5).map { ($0, netflix) }))

        let sections = WatchlistFiltering.browseSections(from: items, context: ctx, subscribed: [8],
                                                         today: today, calendar: calendar)
        XCTAssertEqual(sections.map(\.kind), [.availableOnServices])
    }

    func testRecentlyAddedIsTheNewestSavesCapped() {
        let items = (1...20).map { title($0) }
        let result = shelves(items, context())
        XCTAssertEqual(result[.recentlyAdded], Array(1...WatchlistBrowseRules.recentlyAddedLimit))
    }

    func testAdjacentShelvesNeverShareATitle() {
        let items = (1...30).map { id in
            title(id, id.isMultiple(of: 2) ? "tv" : "movie",
                  released: id.isMultiple(of: 3) ? "2027-0\(id % 9 + 1)-15" : "20\(10 + id % 10)-06-01")
        }
        let ctx = context(providers: [2: netflix, 4: netflix, 9: disney, 12: netflix], watched: [5, 7])

        for subscribed in [Set<Int>(), [8]] {
            let sections = WatchlistFiltering.browseSections(from: items, context: ctx, subscribed: subscribed,
                                                             today: today, calendar: calendar)
            for (above, below) in zip(sections, sections.dropFirst()) {
                let shared = Set(ids(above.items)).intersection(ids(below.items))
                XCTAssertTrue(shared.isEmpty, "\(above.kind) and \(below.kind) both show \(shared)")
            }
        }
    }
}
