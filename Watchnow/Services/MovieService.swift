//
//  MovieService.swift
//  Watchnow
//
//  Created by k.christopoulos on 27/11/21.
//  Refactored for Swift 6 (2025)
//

import Foundation

// Keep the same return types to align with existing models.
// If GenericResultResponse is a typo in your models, we can fix it later across the project.
final class MovieService: BaseNetworkService {

    // MARK: - Public API

    func fetchUpcomingMovies(page: Int) async throws -> GenericResultResponse {
        try await requestRegional { API.Movie.upcoming(page: page, region: $0) }
    }

    func fetchTrendingMovies(page: Int) async throws -> GenericResultResponse {
        try await request(urlString: API.Movie.trending(page: page))
    }

    func fetchLatestMovies(page: Int) async throws -> GenericResultResponse {
        try await requestRegional { API.Movie.nowPlaying(page: page, region: $0) }
    }

    func fetchTopRatedMovies(page: Int) async throws -> GenericResultResponse {
        try await request(urlString: API.Movie.topRated(page: page))
    }

    func fetchNewOnStreaming(region: String,
                             providerIDs: [Int],
                             releasedFrom: String,
                             releasedTo: String,
                             page: Int) async throws -> GenericResultResponse {
        try await request(urlString: API.Movie.newOnStreaming(region: region,
                                                              providerIDs: providerIDs,
                                                              releasedFrom: releasedFrom,
                                                              releasedTo: releasedTo,
                                                              page: page))
    }

    /// Not `requestRegional`: a digital release is a fact about one
    /// country, and the worldwide list it falls back to would be dates the
    /// user can't act on.
    func fetchComingToDigital(region: String,
                              from: String,
                              to: String,
                              page: Int) async throws -> GenericResultResponse {
        try await request(urlString: API.Movie.comingToDigital(region: region, from: from, to: to, page: page))
    }
}

extension MovieService: @unchecked Sendable {}
