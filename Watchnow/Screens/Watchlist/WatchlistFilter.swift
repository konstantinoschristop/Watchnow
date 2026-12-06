//
//  WatchlistFilter.swift
//  Watchnow
//
//  What narrows the watchlist, and the rules that apply it.
//
//  Three questions, each with one answer at a time, each asked where iOS
//  usually asks it: which service (the pills under the title), which folder
//  (the title's own menu, the way Notes and Files pick a folder), and what
//  to show (the view-options menu, the way Photos filters its library).
//  One choice per question keeps every control a native picker with a
//  checkmark, and keeps "why is the list like this?" answerable at a glance.
//
//  Kept apart from the views and from `WatchlistViewModel` so the grid, the
//  list and the Browse shelves all answer "which titles?" from one place —
//  and so that answer can be tested without a screen. Nothing in here reads
//  storage: every per-title fact arrives in a `WatchlistFilterContext`, built
//  by the view model from the copies it already holds. Those stores are
//  `@UserDefault`s, and reading them from a filter pass would mean a full
//  decode per title.
//

import Foundation

// MARK: - Show

/// The view-options menu's filter: one slice of the list at a time, the way
/// Photos offers Favorites or Videos rather than a form of checkboxes.
///
/// Watched and not-watched are the only states the app records
/// (`WatchedStore`), so there's no "watching" or "on hold" here — they would
/// be filters that never match.
enum WatchlistShowFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case toWatch
    case watched
    case movies
    case series

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:     return String(localized: "All Titles", comment: "Watchlist filter: show every saved title")
        case .toWatch: return String(localized: "watchlist.status.toWatch", defaultValue: "To Watch", comment: "Watchlist filter: titles the user hasn't watched yet")
        case .watched: return String(localized: "watchlist.status.watched", defaultValue: "Watched", comment: "Watchlist filter: titles the user has marked watched")
        case .movies:  return String(localized: "Movies", comment: "Search filter chip")
        case .series:  return String(localized: "Series", comment: "Media type label: a TV series")
        }
    }

    var symbol: String {
        switch self {
        case .all:     return "rectangle.stack"
        case .toWatch: return "bookmark"
        case .watched: return "checkmark.circle"
        case .movies:  return "film"
        case .series:  return "tv"
        }
    }

    /// Movie or series reads `inferredScreenType`, not `media_type`: titles
    /// saved by older builds carry no media type, and the poster wall
    /// already settled how to tell those apart.
    func matches(_ result: Result, isWatched: Bool) -> Bool {
        switch self {
        case .all:     return true
        case .toWatch: return !isWatched
        case .watched: return isWatched
        case .movies:  return result.inferredScreenType != .tv
        case .series:  return result.inferredScreenType == .tv
        }
    }
}

// MARK: - Sorting

/// How the grid and the list order what's left after filtering. Browse
/// ignores it — each shelf has an order of its own.
///
/// One direction each, the useful one, as Music and Files do it: newest
/// releases first, best rated first, A to Z.
enum WatchlistSortOption: String, CaseIterable, Identifiable, Hashable, Sendable {
    /// Storage order, newest first — what the watchlist has always shown.
    case recentlyAdded
    case releaseDate
    case rating
    case title

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyAdded: return String(localized: "Recently Added", comment: "Watchlist sort order and Browse shelf: newest saves first")
        case .releaseDate:   return String(localized: "Release Date", comment: "Watchlist sort order: newest release first")
        case .rating:        return String(localized: "watchlist.sort.rating", defaultValue: "Rating", comment: "Watchlist sort order: best TMDB score first")
        case .title:         return String(localized: "Title", comment: "Watchlist sort order: by name, A to Z")
        }
    }
}

// MARK: - Filter state

/// Everything narrowing the watchlist. The default value shows everything.
///
/// Session state: kept on `WatchlistModel`, never persisted. Coming back
/// tomorrow to a list still narrowed to yesterday's mood reads as titles
/// having gone missing.
struct WatchlistFilter: Hashable, Sendable {

    /// TMDB provider id, matched against the one service remembered per
    /// title (`WatchlistManager.providers`).
    var provider: Int?
    /// One of the user's folders. Folders are their own collections and
    /// never mix with streaming services, here or on screen.
    var folder: UUID?
    var show: WatchlistShowFilter = .all

    var isEmpty: Bool { provider == nil && folder == nil && show == .all }

    /// The provider bar: picking a service replaces the last one, picking it
    /// again goes back to everything, and `nil` is the All pill.
    mutating func selectProvider(_ id: Int?) {
        provider = (id == provider) ? nil : id
    }

    /// Whether `result` passes. `ignoringProvider` asks the question the
    /// provider bar needs — which services are there to pick from here?
    func matches(_ result: Result,
                 in context: WatchlistFilterContext,
                 ignoringProvider: Bool = false) -> Bool {
        guard let id = result.id else { return false }
        if !ignoringProvider, let provider,
           context.provider(forID: id)?.id != provider {
            return false
        }
        if let folder, context.folderID(forID: id) != folder {
            return false
        }
        return show.matches(result, isWatched: context.watchedIDs.contains(id))
    }
}

// MARK: - Context

/// The per-title facts a filter pass reads, gathered once per pass.
///
/// Keyed the way the stores key them — TMDB id as a `String` — so building
/// one is a copy of what the view model already holds rather than a
/// conversion of every entry.
struct WatchlistFilterContext {
    /// `WatchlistManager.providers`: the one service remembered per title.
    var providers: [String: SavedProvider] = [:]
    var watchedIDs: Set<Int> = []
    /// `FolderManager.membership`: the folder each filed title is in.
    var membership: [String: UUID] = [:]

    func provider(forID id: Int) -> SavedProvider? {
        providers[String(id)]
    }

    func folderID(forID id: Int) -> UUID? {
        membership[String(id)]
    }
}

/// A streaming service the provider bar offers.
struct WatchlistProviderOption: Identifiable, Hashable {
    let id: Int
    let name: String
    /// TMDB-relative; render through `API.Common.imageUrl(imageId:)`.
    let logoPath: String?
}

// MARK: - Engine

/// The pure half of the watchlist's filtering: apply, sort, offer, shelve.
enum WatchlistFiltering {

    /// `items` narrowed by `filter`. Order is kept.
    static func apply(_ filter: WatchlistFilter,
                      to items: [Result],
                      in context: WatchlistFilterContext) -> [Result] {
        guard !filter.isEmpty else { return items }
        return items.filter { filter.matches($0, in: context) }
    }

    // MARK: Sorting

    /// `items` — which arrive newest-saved first — in `option`'s order.
    ///
    /// Titles missing the value being sorted on (no date announced, no TMDB
    /// votes yet) go last: "unknown" isn't the newest film or the best one.
    /// Ties keep the incoming order, so equal titles stay newest-saved first
    /// and the wall doesn't reshuffle them between renders.
    static func sorted(_ items: [Result], by option: WatchlistSortOption) -> [Result] {
        switch option {
        case .recentlyAdded:
            return items
        case .releaseDate:
            return stableSorted(items, key: \.releaseDay, descending: true)
        case .rating:
            return stableSorted(items, key: \.tmdbScore, descending: true)
        case .title:
            return items.enumerated()
                .sorted { lhs, rhs in
                    switch lhs.element.getResultTitle().localizedStandardCompare(rhs.element.getResultTitle()) {
                    case .orderedAscending:  return true
                    case .orderedDescending: return false
                    case .orderedSame:       return lhs.offset < rhs.offset
                    }
                }
                .map(\.element)
        }
    }

    private static func stableSorted<Key: Comparable>(_ items: [Result],
                                                      key: KeyPath<Result, Key?>,
                                                      descending: Bool) -> [Result] {
        items.enumerated()
            .sorted { lhs, rhs in
                switch (lhs.element[keyPath: key], rhs.element[keyPath: key]) {
                case let (l?, r?) where l != r:
                    return descending ? l > r : l < r
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    return lhs.offset < rhs.offset
                }
            }
            .map(\.element)
    }

    // MARK: Provider bar

    /// The services worth a pill: the ones titles in view stream on, given
    /// the folder and the show filter — so every pill leads somewhere — plus
    /// the picked one, so a pick can always be seen and undone.
    ///
    /// Services the user has come first, in the app's usual order, then other
    /// subscriptions, then rental storefronts — each by how much of the list
    /// is on them. "What can I watch" comes before "what can I pay for".
    static func providerOptions(in items: [Result],
                                filter: WatchlistFilter,
                                context: WatchlistFilterContext,
                                subscribed: Set<Int>) -> [WatchlistProviderOption] {
        var options: [Int: WatchlistProviderOption] = [:]
        var counts: [Int: Int] = [:]
        var rentalOnly: [Int: Bool] = [:]

        for item in items {
            guard let id = item.id, let provider = context.provider(forID: id) else { continue }
            let inView = filter.matches(item, in: context, ignoringProvider: true)
            guard inView || provider.id == filter.provider else { continue }
            options[provider.id] = options[provider.id]
                ?? WatchlistProviderOption(id: provider.id, name: provider.name, logoPath: provider.logoPath)
            if inView { counts[provider.id, default: 0] += 1 }
            rentalOnly[provider.id] = (rentalOnly[provider.id] ?? true) && provider.availability == .rent
        }

        let rank = StreamingProviderCatalog.rank
        return options.values.sorted { lhs, rhs in
            let lhsOwned = subscribed.contains(lhs.id), rhsOwned = subscribed.contains(rhs.id)
            if lhsOwned != rhsOwned { return lhsOwned }
            if lhsOwned {
                let l = rank[lhs.id] ?? .max, r = rank[rhs.id] ?? .max
                if l != r { return l < r }
            }
            let lhsRental = rentalOnly[lhs.id] ?? false, rhsRental = rentalOnly[rhs.id] ?? false
            if lhsRental != rhsRental { return rhsRental }
            let l = counts[lhs.id] ?? 0, r = counts[rhs.id] ?? 0
            if l != r { return l > r }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

// MARK: - Browse shelves

/// One horizontal shelf in Browse.
struct WatchlistBrowseSection: Identifiable, Hashable {

    enum Kind: String, CaseIterable, Sendable {
        /// Unwatched, included with a service the user has.
        case availableOnServices
        /// The same shelf for someone who hasn't said which services they
        /// have: included with any subscription.
        case streamingNow
        /// Unwatched and not out yet, soonest first.
        case comingSoon
        /// The newest saves.
        case recentlyAdded

        var title: String {
            switch self {
            case .availableOnServices: return String(localized: "Available on Your Services", comment: "Watchlist Browse shelf: saved titles included with a service the user has")
            case .streamingNow:        return String(localized: "Streaming Now", comment: "Watchlist Browse shelf: saved titles included with a streaming subscription")
            case .comingSoon:          return String(localized: "Coming Soon", comment: "Home feed section title")
            case .recentlyAdded:       return WatchlistSortOption.recentlyAdded.title
            }
        }
    }

    let kind: Kind
    let items: [Result]

    var id: Kind { kind }
}

/// What decides each shelf. Named so the limits read as decisions, and so
/// the tests can state them back.
enum WatchlistBrowseRules {
    /// Enough to fill a screen and a half of the shelf.
    static let recentlyAddedLimit = 12
}

extension WatchlistFiltering {

    /// The Browse shelves for `items` — already filtered, newest-saved first.
    ///
    /// Three questions, in the order they're asked: what can I watch now,
    /// what's about to arrive, and what did I save lately. Everything is
    /// drawn from the list itself; no shelf guesses at taste. A shelf with
    /// nothing on it isn't shown.
    ///
    /// The first two are about what to watch, so they leave watched titles
    /// out; Recently Added is a record of saving and keeps them, dimmed like
    /// everywhere else. It also skips whatever the shelf directly above it
    /// shows, so two shelves side by side never lead with the same covers.
    /// The other two can't overlap: something already streaming isn't
    /// counted as coming.
    ///
    /// "Continue Watching" isn't here: the app records whether a title was
    /// watched, not how far in someone is.
    static func browseSections(from items: [Result],
                               context: WatchlistFilterContext,
                               subscribed: Set<Int>,
                               today: Date = Date(),
                               calendar: Calendar = .current) -> [WatchlistBrowseSection] {
        let todayKey = ReleaseDay.key(for: today, calendar: calendar)

        let unwatched = items.filter { item in
            item.id.map { !context.watchedIDs.contains($0) } ?? false
        }

        // Is on a subscription — and, when we know theirs, one of theirs.
        let available = unwatched.filter { item in
            guard let id = item.id, let provider = context.provider(forID: id),
                  provider.availability == .stream else { return false }
            return subscribed.isEmpty || subscribed.contains(provider.id)
        }
        let rank = StreamingProviderCatalog.rank
        let availableGrouped = available.enumerated()
            .sorted { lhs, rhs in
                // Grouped by service so a shelf reads as "the Netflix ones,
                // then the Disney+ ones"; newest-saved first within each.
                let l = lhs.element.id.flatMap(context.provider(forID:))
                let r = rhs.element.id.flatMap(context.provider(forID:))
                let lRank = l.flatMap { rank[$0.id] } ?? .max
                let rRank = r.flatMap { rank[$0.id] } ?? .max
                if lRank != rRank { return lRank < rRank }
                if l?.id != r?.id {
                    return (l?.name ?? "").localizedStandardCompare(r?.name ?? "") == .orderedAscending
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        // Something already streaming isn't "coming", whatever its date
        // says — a series' premiere date can sit in the future while its
        // service lists it.
        let availableIDs = Set(available.compactMap(\.id))
        let comingSoon = stableSorted(
            unwatched.filter { item in
                guard let id = item.id, !availableIDs.contains(id) else { return false }
                return (item.releaseDay ?? "") > todayKey
            },
            key: \.releaseDay, descending: false)

        let factual: [(WatchlistBrowseSection.Kind, [Result])] = [
            (subscribed.isEmpty ? .streamingNow : .availableOnServices, availableGrouped),
            (.comingSoon, comingSoon)
        ]
        var sections = factual
            .filter { !$0.1.isEmpty }
            .map { WatchlistBrowseSection(kind: $0.0, items: $0.1) }

        let above = Set(sections.last?.items.compactMap(\.id) ?? [])
        let recentlyAdded = items
            .filter { $0.id.map { !above.contains($0) } ?? false }
            .prefix(WatchlistBrowseRules.recentlyAddedLimit)
        if !recentlyAdded.isEmpty {
            sections.append(WatchlistBrowseSection(kind: .recentlyAdded, items: Array(recentlyAdded)))
        }
        return sections
    }
}

// MARK: - Release dates

/// Release days as TMDB writes them, `yyyy-MM-dd`.
///
/// Compared as strings rather than parsed: the format sorts correctly as
/// text, and `Result.releaseDate()` builds a `DateFormatter` per call —
/// fine for one title, not for a sort comparator over the whole list.
enum ReleaseDay {

    /// Today, or any day, in the same shape — in the user's calendar, since
    /// "out yet?" is a question about where they are.
    static func key(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
    }
}

extension Result {

    /// The first release day TMDB gave, if it's a real one — movies'
    /// `release_date`, else a series' `first_air_date`. Empty strings are
    /// TMDB's "not announced" and count as no date.
    var releaseDay: String? {
        for raw in [release_date, first_air_date] {
            guard let raw, raw.count >= 4, raw.prefix(4).allSatisfy(\.isNumber) else { continue }
            return raw
        }
        return nil
    }

    /// TMDB's score, or nil when nobody has voted — TMDB reports an unrated
    /// title as 0, which would otherwise sort as the worst film on the list.
    var tmdbScore: Double? {
        guard let vote_average, vote_average > 0 else { return nil }
        return vote_average
    }
}
