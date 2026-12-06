//
//  HomeFeedRowsTests.swift
//  WatchnowTests
//
//  The home feed's tab-specific rows: New on Your Services and Coming to
//  Digital on Movies, Premieres Soon and Limited Series on Series. The
//  queries they send, the days they're built from, and the one correction
//  TMDB's answers need. No network.
//

import XCTest
@testable import Watchnow

final class HomeFeedRowsTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    private func context(providers: [Int] = []) -> FeedRowContext {
        let today = DateComponents(calendar: utc, year: 2026, month: 12, day: 6).date ?? Date()
        return FeedRowContext(region: "GR", providerIDs: providers, today: today, calendar: utc)
    }

    private func film(_ id: Int, released: String?) -> Result {
        var result = Result.stub(id: id, mediaType: "movie")
        result.release_date = released
        return result
    }

    // MARK: - Days

    func testDaysCountFromToday() {
        let ctx = context()
        XCTAssertEqual(ctx.day(0), "2026-12-06")
        XCTAssertEqual(ctx.day(1), "2026-12-07")
        XCTAssertEqual(ctx.day(-FeedRows.newOnStreamingDays), "2026-06-09")
        XCTAssertEqual(ctx.day(FeedRows.comingToDigitalDays), "2027-02-04")
    }

    // MARK: - Queries

    func testNewOnStreamingAsksForTheUsersServices() {
        let url = API.Movie.newOnStreaming(region: "GR", providerIDs: [8, 337],
                                           releasedFrom: "2026-06-09", releasedTo: "2026-12-06", page: 1)
        XCTAssertTrue(url.contains("/discover/movie?"))
        XCTAssertTrue(url.contains("&watch_region=GR"))
        XCTAssertTrue(url.contains("&with_watch_monetization_types=flatrate"))
        XCTAssertTrue(url.contains("&with_watch_providers=8|337"))
        XCTAssertTrue(url.contains("&primary_release_date.gte=2026-06-09"))
        XCTAssertTrue(url.contains("&primary_release_date.lte=2026-12-06"))
        XCTAssertTrue(url.contains("&sort_by=popularity.desc"))
    }

    /// Without services it covers every subscription in the region, rather
    /// than asking for none.
    func testNewOnStreamingWithoutServicesCoversAnySubscription() {
        let url = API.Movie.newOnStreaming(region: "US", providerIDs: [],
                                           releasedFrom: "2026-06-09", releasedTo: "2026-12-06", page: 1)
        XCTAssertFalse(url.contains("with_watch_providers"))
        XCTAssertTrue(url.contains("&with_watch_monetization_types=flatrate"))
    }

    func testComingToDigitalAsksForTheRegionsDigitalReleases() {
        let url = API.Movie.comingToDigital(region: "DE", from: "2026-12-07", to: "2027-02-04", page: 2)
        XCTAssertTrue(url.contains("&region=DE"))
        XCTAssertTrue(url.contains("&with_release_type=4"))
        XCTAssertTrue(url.contains("&release_date.gte=2026-12-07"))
        XCTAssertTrue(url.contains("&release_date.lte=2027-02-04"))
        XCTAssertTrue(url.hasSuffix("&page=2"))
    }

    func testPremieresSoonIsNewSeriesOfTheUsualKinds() {
        let url = API.TV.premieringSoon(from: "2026-12-07", to: "2027-03-06", page: 1)
        XCTAssertTrue(url.contains("/discover/tv?"))
        XCTAssertTrue(url.contains("&first_air_date.gte=2026-12-07"))
        XCTAssertTrue(url.contains("&first_air_date.lte=2027-03-06"))
        XCTAssertTrue(url.contains("&include_null_first_air_dates=false"))
        XCTAssertTrue(url.contains("&with_type=0|2|4"))
    }

    func testLimitedSeriesIsMiniseriesEnoughPeopleWatched() {
        let url = API.TV.limitedSeries(page: 1)
        XCTAssertTrue(url.contains("&with_type=2"))
        XCTAssertTrue(url.contains("&vote_count.gte=200"))
        XCTAssertTrue(url.contains("&sort_by=popularity.desc"))
    }

    // MARK: - Still to come

    /// TMDB returns each film's earliest digital release; one already past
    /// means the film is out, and its card would show the wrong day.
    func testComingToDigitalDropsFilmsAlreadyOut() {
        let response = GenericResultResponse(results: [film(1, released: "2026-10-06"),
                                                       film(2, released: "2026-12-06"),
                                                       film(3, released: "2026-12-18"),
                                                       film(4, released: nil),
                                                       film(5, released: "2027-01-15")],
                                             total_pages: 4,
                                             total_results: 70)

        let upcoming = FeedRows.stillToCome(response, after: "2026-12-06")
        XCTAssertEqual(upcoming.results.compactMap(\.id), [3, 5])
        XCTAssertEqual(upcoming.total_pages, 4, "Paging carries on from TMDB's count")
    }

    // MARK: - Sections

    func testNewOnServicesSaysWhoseServicesItMeans() {
        XCTAssertEqual(ViewSections.newOnServicesMovies.title(hasServices: true),
                       ViewSections.newOnServicesMovies.cleanTitle)
        XCTAssertNotEqual(ViewSections.newOnServicesMovies.title(hasServices: false),
                          ViewSections.newOnServicesMovies.cleanTitle)
        XCTAssertEqual(ViewSections.limitedSeries.title(hasServices: false),
                       ViewSections.limitedSeries.cleanTitle)
    }

    func testOnlyNewOnServicesDependsOnTheUsersServices() {
        let own: [ViewSections] = [.newOnServicesMovies, .comingToDigitalMovies, .premieresSoonSeries, .limitedSeries]
        XCTAssertEqual(own.filter(\.dependsOnServices), [.newOnServicesMovies])
    }

    func testUpcomingRowsShowTheDayAndThinDigitalRowsHide() {
        XCTAssertTrue(ViewSections.comingToDigitalMovies.showsReleaseDay)
        XCTAssertTrue(ViewSections.premieresSoonSeries.showsReleaseDay)
        XCTAssertTrue(ViewSections.upcomingMovies.showsReleaseDay)
        XCTAssertFalse(ViewSections.newOnServicesMovies.showsReleaseDay)
        XCTAssertEqual(ViewSections.comingToDigitalMovies.minimumCount, 5)
        XCTAssertEqual(ViewSections.limitedSeries.minimumCount, 1)
    }

    func testEachTabOffersItsOwnRows() {
        XCTAssertEqual(MovieService().ownSections, [.newOnServicesMovies, .comingToDigitalMovies])
        XCTAssertEqual(SeriesService().ownSections, [.premieresSoonSeries, .limitedSeries])
        XCTAssertTrue(MovieService().ownSections.allSatisfy { $0.screenType == .movie })
        XCTAssertTrue(SeriesService().ownSections.allSatisfy { $0.screenType == .tv })
    }
}
