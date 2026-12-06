//
//  MoviesViewModel.swift
//  Watchnow
//
//  Created by Konstantinos Christopoulos on 30/7/22.
//

import Foundation

@MainActor
class MoviesViewModel: BaseContentViewModel {
    
    @Published var model: MoviesModel
    
    init(model: MoviesModel,
         service: MovieService = MovieService()) {
        
        self.model = model
        super.init(service: service)
    }
}

extension MovieService: ContentService {
    var screenType: ScreenTypes { .movie }

    func fetchTrending(page: Int) async throws -> GenericResultResponse {
        try await fetchTrendingMovies(page: page)
    }
    
    func fetchUpcomingOrAiring(page: Int) async throws -> GenericResultResponse {
        try await fetchUpcomingMovies(page: page)
    }
    
    func fetchLatest(page: Int) async throws -> GenericResultResponse {
        try await fetchLatestMovies(page: page)
    }

    func fetchTopRated(page: Int) async throws -> GenericResultResponse {
        try await fetchTopRatedMovies(page: page)
    }

    var ownSections: [ViewSections] { [.newOnServicesMovies, .comingToDigitalMovies] }

    func fetchRow(_ section: ViewSections,
                  page: Int,
                  context: FeedRowContext) async throws -> GenericResultResponse {
        switch section {
        case .newOnServicesMovies:
            return try await fetchNewOnStreaming(region: context.region,
                                                 providerIDs: context.providerIDs,
                                                 releasedFrom: context.day(-FeedRows.newOnStreamingDays),
                                                 releasedTo: context.day(0),
                                                 page: page)
        case .comingToDigitalMovies:
            let response = try await fetchComingToDigital(region: context.region,
                                                          from: context.day(1),
                                                          to: context.day(FeedRows.comingToDigitalDays),
                                                          page: page)
            return FeedRows.stillToCome(response, after: context.day(0))
        default:
            return GenericResultResponse(results: [])
        }
    }
}
