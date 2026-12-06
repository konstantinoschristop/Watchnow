//
//  APIKeys.swift
//  Watchnow
//
//  Created by k.christopoulos on 1/8/21.
//

import Foundation

enum API {
    static let key = "8a5d569103b429228d23a32db4b9a426"
    static let baseURL = "https://api.themoviedb.org/3"
    static let imageBaseURL = "https://image.tmdb.org/t/p/original/"
    static let youtubeBaseURL = "https://www.youtube.com/watch?v="

    /// The device's language, in the form TMDB's `language` parameter takes:
    /// `el-GR`, `pt-BR`, `zh-TW`.
    ///
    /// Read from `Locale.preferredLanguages` rather than `Locale.current`.
    /// `Locale.current` reports the language the app runs in, which falls
    /// back to English wherever the app has no translation of its own — but
    /// TMDB may well have the user's language even then.
    ///
    /// TMDB matches on the language and only prefers the region, so a pair it
    /// has no translation for still lands: `el-CY` gets Greek, `en-GR` English.
    /// Gaps in a translation are filled from English by `TranslationBackfill`.
    static var language: String {
        tmdbLanguage(for: Locale.preferredLanguages.first)
    }

    /// `language` for a given BCP 47 identifier, such as an entry of
    /// `Locale.preferredLanguages`.
    static func tmdbLanguage(for identifier: String?) -> String {
        guard let identifier else { return "en-US" }
        let language = Locale.Language(identifier: identifier)
        guard let code = language.languageCode?.identifier(.alpha2) else { return "en-US" }
        let region = language.region?.identifier

        switch (code, region) {
        case ("zh", _):
            // TMDB keys Chinese by region, not script, and serves `zh-Hant`
            // the simplified translation.
            guard language.script == .hanTraditional else { return "zh-CN" }
            return region == "HK" || region == "MO" ? "zh-HK" : "zh-TW"
        case ("es", "419"):
            // iOS's Latin-American Spanish. TMDB reads `es-419` as Spain's.
            return "es-MX"
        case (_, let region?) where region.count == 2:
            return "\(code)-\(region)"
        default:
            return code
        }
    }

    /// `language` without its region: `el`, `pt`. What TMDB tags each video
    /// and each title's `original_language` with.
    static var languageCode: String {
        String(language.prefix(2))
    }

    /// The device's region. Where the user is, not the region implied by
    /// their language: a Greek speaker in Germany gets German cinemas.
    static var region: String {
        Locale.current.region?.identifier ?? "US"
    }

    /// The same request in English, to fill in what the device language's
    /// translation leaves out. Nil when the request is already in English or
    /// asks for no language at all.
    static func englishFallback(for urlString: String) -> String? {
        let localized = "&language=\(language)"
        guard !language.hasPrefix("en"), urlString.contains(localized) else { return nil }
        return urlString.replacingOccurrences(of: localized, with: "&language=en-US")
    }

    /// The width TMDB should render a still at.
    ///
    /// Everything in the app has historically asked for `original`, which is
    /// the studio master — routinely 2000px wide and a couple of megabytes.
    /// Drawing one of those in a 120pt grid cell means downloading roughly
    /// fifty times the pixels that will ever be shown, and thirty of them at
    /// once is why onboarding's grids used to fill in one poster at a time.
    ///
    /// `Kingfisher.downsampling` does not help here: it shrinks the image
    /// *after* the full master has come down the wire, so it saves decode
    /// time and memory but not a single byte of network.
    enum ImageWidth: String {
        /// Three-across poster grids and the onboarding wall. 342px covers a
        /// ~120pt cell at 3x with a few pixels to spare.
        case poster = "w342"
        /// Full-width backdrops and hero art.
        case backdrop = "w780"
        /// A backdrop scaled *up* to fill a short, full-bleed band — the
        /// details hero, where a 16:9 still is cropped at the sides to fill
        /// a strip ~1.3:1 and 780px would be visibly soft at 3x.
        case heroBackdrop = "w1280"
        /// A title's logo on a hero: at most ~280pt wide, so 500px is sharp
        /// at 2x and close at 3x for lettering that's mostly flat colour.
        case logo = "w500"
        /// The master. Only for something being viewed at full size.
        case original
    }

    enum Common {
        static func credits(type: String, for id: String) -> String {
            return "\(API.baseURL)/\(type)/\(id)/credits?api_key=\(API.key)&language=\(API.language)"
        }
        /// TMDB's own "people who liked this also liked" list. Used to build
        /// the taste graph — it's collaborative filtering we get for free,
        /// and a far better signal than genre overlap.
        static func recommendations(type: String, for id: String, page: Int = 1) -> String {
            return "\(API.baseURL)/\(type)/\(id)/recommendations?api_key=\(API.key)&language=\(API.language)&page=\(page)"
        }
        static func similar(type: String, for id: String, page: Int = 1) -> String {
            return "\(API.baseURL)/\(type)/\(id)/similar?api_key=\(API.key)&language=\(API.language)&page=\(page)"
        }
        /// Always English. Reviews are written by people, not translated, and
        /// TMDB returns only those written in the requested language — Fight
        /// Club has twelve in English and none in Greek.
        static func reviews(type: String, for id: String, page: Int = 1) -> String {
            return "\(API.baseURL)/\(type)/\(id)/reviews?api_key=\(API.key)&language=en-US&page=\(page)"
        }
        /// Videos in the device language, then English, then ones with no
        /// language at all. `language` alone returns only the first: most
        /// titles have no Greek trailer, and would have no trailer.
        static func videos(type: String, for id: String) -> String {
            let languages = [API.languageCode, "en", "null"].reduce(into: [String]()) { list, code in
                if !list.contains(code) { list.append(code) }
            }
            return "\(API.baseURL)/\(type)/\(id)/videos?api_key=\(API.key)&language=\(API.language)&include_video_language=\(languages.joined(separator: ","))"
        }
        static func season(tvId: Int, seasonNumber: Int) -> String {
            return "\(API.baseURL)/tv/\(tvId)/season/\(seasonNumber)?api_key=\(API.key)&language=\(API.language)"
        }
        static func person(id: Int) -> String {
            return "\(API.baseURL)/person/\(id)?api_key=\(API.key)&language=\(API.language)"
        }
        static func personCombinedCredits(id: Int) -> String {
            return "\(API.baseURL)/person/\(id)/combined_credits?api_key=\(API.key)&language=\(API.language)"
        }
        /// TMDB's genre names for `type` ("movie" or "tv") — see `GenreNames`.
        static func genres(type: String) -> String {
            return "\(API.baseURL)/genre/\(type)/list?api_key=\(API.key)&language=\(API.language)"
        }
        static func collection(id: Int) -> String {
            return "\(API.baseURL)/collection/\(id)?api_key=\(API.key)&language=\(API.language)"
        }
        static func watchProviders(type: String, id: String) -> String {
            return "\(API.baseURL)/\(type)/\(id)/watch/providers?api_key=\(API.key)"
        }

        /// Thematic tags TMDB attaches to a title ("time travel",
        /// "dystopia"). Feeds Movie Coach's theme matching. No language
        /// parameter — the endpoint ignores it.
        static func keywords(type: String, for id: String) -> String {
            return "\(API.baseURL)/\(type)/\(id)/keywords?api_key=\(API.key)"
        }

        /// Edits TMDB recorded for a title inside a date window (max 14
        /// days per TMDB's docs; dates are yyyy-MM-dd). What's New uses it
        /// as a cheap "did anything move at all?" pre-filter before
        /// re-fetching a title's details.
        static func changes(type: String, for id: String, startDate: String, endDate: String) -> String {
            return "\(API.baseURL)/\(type)/\(id)/changes?api_key=\(API.key)&start_date=\(startDate)&end_date=\(endDate)"
        }

        /// A title's images — logos, posters, stills — in `languageCode`,
        /// English, or with no text in them, the order `TitleLogoStore`
        /// prefers them in.
        static func logos(type: String, id: Int, languageCode: String) -> String {
            return "\(API.baseURL)/\(type)/\(id)/images?api_key=\(API.key)&include_image_language=\(languageCode),en,null"
        }

        /// Region-scoped catalogue of streaming services TMDB knows about,
        /// used to populate the "Browse by streaming service" tile row.
        static func providersList(type: String, region: String) -> String {
            return "\(API.baseURL)/watch/providers/\(type)?api_key=\(API.key)&language=\(API.language)&watch_region=\(region)"
        }

        /// Discover endpoint filtered to titles available on a specific
        /// streaming service in the user's region. `flatrate` restricts
        /// to subscription content (no rent / buy / ads).
        ///
        /// The feed's row only ever asks for the most popular titles; the
        /// rest is for the provider's "See all" screen. Every filter is
        /// appended only when set, so the row's URL is the one it always was.
        ///
        /// - Parameter releasedOnOrBefore: yyyy-MM-dd. Caps the release date
        ///   (a film's or a series' first air date), so sorting by newest
        ///   doesn't lead with titles a service has announced but not yet put up.
        static func discoverByProvider(type: String,
                                       providerID: Int,
                                       region: String,
                                       genreID: Int? = nil,
                                       sortBy: String = "popularity.desc",
                                       voteCountGTE: Int? = nil,
                                       releasedOnOrBefore: String? = nil,
                                       page: Int = 1) -> String {
            var url = "\(API.baseURL)/discover/\(type)?api_key=\(API.key)&language=\(API.language)&watch_region=\(region)&with_watch_providers=\(providerID)&with_watch_monetization_types=flatrate&sort_by=\(sortBy)"
            if let genreID {
                url += "&with_genres=\(genreID)"
            }
            if let voteCountGTE {
                url += "&vote_count.gte=\(voteCountGTE)"
            }
            if let releasedOnOrBefore {
                let field = type == ScreenTypes.tv.rawValue ? "first_air_date" : "primary_release_date"
                url += "&\(field).lte=\(releasedOnOrBefore)"
            }
            return url + "&page=\(page)"
        }

        /// Movie Night's candidate query. Genre IDs are OR'd (`a|b`),
        /// `runtimeLTE` caps the length, and a supplied provider set scopes
        /// to subscription (`flatrate`) availability in `region`. A
        /// `vote_count` floor keeps obscure, barely-rated titles out of the
        /// deck. Movies-only for now — Phase 1 scope.
        static func discoverMovies(genreIDs: [Int],
                                   runtimeLTE: Int?,
                                   providerIDs: [Int],
                                   region: String,
                                   sortBy: String = "popularity.desc",
                                   voteCountGTE: Int = 200,
                                   page: Int = 1) -> String {
            discover(type: ScreenTypes.movie.rawValue,
                     genreIDs: genreIDs,
                     runtimeLTE: runtimeLTE,
                     providerIDs: providerIDs,
                     region: region,
                     sortBy: sortBy,
                     voteCountGTE: voteCountGTE,
                     page: page)
        }

        /// The same query for either media type.
        ///
        /// Split out of `discoverMovies` when onboarding needed the series
        /// half of "popular in the genres you like, on the services you
        /// have". Movie Night still calls the movies-only wrapper above and
        /// builds a byte-identical URL.
        static func discover(type: String,
                             genreIDs: [Int],
                             runtimeLTE: Int?,
                             providerIDs: [Int],
                             region: String,
                             sortBy: String = "popularity.desc",
                             voteCountGTE: Int = 200,
                             page: Int = 1) -> String {
            var url = "\(API.baseURL)/discover/\(type)?api_key=\(API.key)&language=\(API.language)&include_adult=false&sort_by=\(sortBy)&vote_count.gte=\(voteCountGTE)&page=\(page)"
            if !genreIDs.isEmpty {
                url += "&with_genres=\(genreIDs.map(String.init).joined(separator: "|"))"
            }
            if let runtimeLTE {
                url += "&with_runtime.lte=\(runtimeLTE)"
            }
            if !providerIDs.isEmpty {
                url += "&watch_region=\(region)&with_watch_providers=\(providerIDs.map(String.init).joined(separator: "|"))&with_watch_monetization_types=flatrate"
            }
            return url
        }
        /// Discover scoped to one genre, for either media type. Powers the
        /// search screen's "Browse by genre" chips. The `vote_count` floor
        /// keeps the shelf to titles enough people have actually rated —
        /// without it a genre browse leads with obscure entries that happen
        /// to carry the tag.
        static func discoverByGenre(type: String,
                                    genreID: Int,
                                    page: Int = 1,
                                    voteCountGTE: Int = 150) -> String {
            return "\(API.baseURL)/discover/\(type)?api_key=\(API.key)&language=\(API.language)&include_adult=false&sort_by=popularity.desc&vote_count.gte=\(voteCountGTE)&with_genres=\(genreID)&page=\(page)"
        }

        /// - Parameter appending: sub-requests TMDB folds into the same
        ///   response (`append_to_response`) — the details screen asks for
        ///   age ratings and, for series, the IMDb id. Empty for every other
        ///   caller, so the list backfill's lookups stay as small as they
        ///   were.
        static func details(screenType: String, id: String, appending: [String] = []) -> String {
            let extras = appending.isEmpty ? "" : "&append_to_response=" + appending.joined(separator: ",")
            return "\(API.baseURL)/\(screenType)/\(id)?api_key=\(API.key)&language=\(API.language)\(extras)"
        }
        static func imageUrl(imageId: String) -> String {
            return API.imageBaseURL + imageId
        }

        /// The same still at a specific width. `imageId` arrives from TMDB
        /// with its own leading slash, which is why there isn't one here.
        static func imageUrl(imageId: String, width: API.ImageWidth) -> String {
            return "https://image.tmdb.org/t/p/\(width.rawValue)\(imageId)"
        }
        static func youtubeUrl(videoId: String) -> String {
            return API.youtubeBaseURL + videoId
        }
    }

    enum Movie {
        /// `region` scopes the list to release dates in that country; nil
        /// means anywhere in the world. See `BaseNetworkService.requestRegional`.
        static func upcoming(page: Int, region: String?) -> String {
            return "\(API.baseURL)/movie/upcoming?api_key=\(API.key)&language=\(API.language)&page=\(page)" + regionQuery(region)
        }
        static func trending(page: Int) -> String {
            return "\(API.baseURL)/trending/movie/day?api_key=\(API.key)&language=\(API.language)&page=\(page)"
        }
        /// See `upcoming` for `region`.
        static func nowPlaying(page: Int, region: String?) -> String {
            return "\(API.baseURL)/movie/now_playing?api_key=\(API.key)&language=\(API.language)&page=\(page)" + regionQuery(region)
        }
        private static func regionQuery(_ region: String?) -> String {
            region.map { "&region=\($0)" } ?? ""
        }
        /// `/discover/movie` sorted by weighted average with a 5 000-vote
        /// floor. TMDB's `/movie/top_rated` endpoint applies its own
        /// Bayesian filter but uses ~300 votes as the minimum, which lets
        /// niche titles with a handful of perfect ratings outrank genuine
        /// classics. Requiring 5 000 votes ensures only widely-seen,
        /// widely-rated films appear — Shawshank, The Godfather, etc.
        static func topRated(page: Int) -> String {
            return "\(API.baseURL)/discover/movie?api_key=\(API.key)&language=\(API.language)&sort_by=vote_average.desc&vote_count.gte=30000&page=\(page)"
        }

        /// Films first released between the two days (yyyy-MM-dd) that are
        /// included with a subscription in `region` — on one of
        /// `providerIDs`, or on any service when that's empty. Most popular
        /// first.
        ///
        /// TMDB knows where a film streams, not when it got there, so this is
        /// "recent films you can stream", not "just added": a film that came
        /// out in cinemas in the summer and reached Netflix last week is in;
        /// a ten-year-old one Netflix added yesterday isn't.
        static func newOnStreaming(region: String,
                                   providerIDs: [Int],
                                   releasedFrom: String,
                                   releasedTo: String,
                                   page: Int) -> String {
            var url = "\(API.baseURL)/discover/movie?api_key=\(API.key)&language=\(API.language)&include_adult=false&watch_region=\(region)&with_watch_monetization_types=flatrate&primary_release_date.gte=\(releasedFrom)&primary_release_date.lte=\(releasedTo)&sort_by=popularity.desc&page=\(page)"
            if !providerIDs.isEmpty {
                url += "&with_watch_providers=\(providerIDs.map(String.init).joined(separator: "|"))"
            }
            return url
        }

        /// Films whose digital release in `region` — TMDB's release type 4,
        /// to stream, rent or buy at home — falls between the two days
        /// (yyyy-MM-dd). Most popular first.
        ///
        /// With `region` and a release type set, TMDB matches the dates
        /// against that country's releases of that type, and returns the
        /// earliest of them as `release_date`.
        static func comingToDigital(region: String,
                                    from: String,
                                    to: String,
                                    page: Int) -> String {
            return "\(API.baseURL)/discover/movie?api_key=\(API.key)&language=\(API.language)&include_adult=false&region=\(region)&with_release_type=4&release_date.gte=\(from)&release_date.lte=\(to)&sort_by=popularity.desc&page=\(page)"
        }
    }

    enum TV {
        static func airingToday(page: Int) -> String {
            return "\(API.baseURL)/tv/on_the_air?api_key=\(API.key)&language=\(API.language)&page=\(page)"
        }
        static func trending(page: Int) -> String {
            return "\(API.baseURL)/trending/tv/day?api_key=\(API.key)&language=\(API.language)&page=\(page)"
        }
        /// `/discover/tv` sorted by weighted average with a 1 000-vote
        /// floor. TV shows accumulate fewer votes than movies on TMDB, so
        /// 1 000 is the right threshold to filter out niche high-rated
        /// content while still surfacing Breaking Bad, Band of Brothers, etc.
        static func topRated(page: Int) -> String {
            return "\(API.baseURL)/discover/tv?api_key=\(API.key)&language=\(API.language)&sort_by=vote_average.desc&vote_count.gte=12000&page=\(page)"
        }

        /// Series whose first episode airs between the two days (yyyy-MM-dd),
        /// most anticipated first. New series only — a returning show's new
        /// season keeps its original first air date.
        ///
        /// Limited to scripted series, miniseries and documentaries (TMDB
        /// types 4, 2 and 0): talk, news and reality launches outnumber them
        /// and aren't what "a new series" means to most people.
        static func premieringSoon(from: String, to: String, page: Int) -> String {
            return "\(API.baseURL)/discover/tv?api_key=\(API.key)&language=\(API.language)&include_adult=false&include_null_first_air_dates=false&first_air_date.gte=\(from)&first_air_date.lte=\(to)&with_type=0|2|4&sort_by=popularity.desc&page=\(page)"
        }

        /// Miniseries (TMDB type 2), most popular first. A vote floor keeps
        /// it to ones enough people have actually watched — the type is set
        /// on plenty of obscure entries.
        static func limitedSeries(page: Int) -> String {
            return "\(API.baseURL)/discover/tv?api_key=\(API.key)&language=\(API.language)&include_adult=false&with_type=2&vote_count.gte=200&sort_by=popularity.desc&page=\(page)"
        }
    }

    enum Search {
        static func multi(query: String, page: Int = 1) -> String {
            let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            return "\(API.baseURL)/search/multi?api_key=\(API.key)&language=\(API.language)&include_adult=false&query=\(encodedQuery)&page=\(page)"
        }
    }

}
