//
//  SeriesViewModel.swift
//  Watchnow
//
//  Created by Konstantinos Christopoulos on 30/7/22.
//

import Foundation

@MainActor
class SeriesViewModel: BaseContentViewModel {
    
    @Published var model: SeriesModel
    
    init(model: SeriesModel,
         service: SeriesService = SeriesService()) {
        
        self.model = model
        super.init(service: service)
    }
}

extension SeriesService: ContentService {
    var screenType: ScreenTypes { .tv }

    func fetchTrending(page: Int) async throws -> GenericResultResponse {
        try await fetchTrendingSeries(page: page)
    }
    
    func fetchUpcomingOrAiring(page: Int) async throws -> GenericResultResponse {
        try await fetchAiringTodaySeries(page: page)
    }
    
    func fetchLatest(page: Int) async throws -> GenericResultResponse {
        try await fetchLatestSeries(page: page)
    }

    func fetchTopRated(page: Int) async throws -> GenericResultResponse {
        try await fetchTopRatedSeries(page: page)
    }

    var ownSections: [ViewSections] { [.premieresSoonSeries, .limitedSeries] }

    func fetchRow(_ section: ViewSections,
                  page: Int,
                  context: FeedRowContext) async throws -> GenericResultResponse {
        switch section {
        case .premieresSoonSeries:
            return try await fetchPremieringSoon(from: context.day(1),
                                                 to: context.day(FeedRows.premieresSoonDays),
                                                 page: page)
        case .limitedSeries:
            return try await fetchLimitedSeries(page: page)
        default:
            return GenericResultResponse(results: [])
        }
    }
}
