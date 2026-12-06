//
//  WatchlistModel.swift
//  Watchnow
//
//  Created by k.christopoulos on 14/10/23.
//

import Foundation

struct WatchlistModel {

    // MARK: - Layout

    /// How saved titles are presented. Persisted by the view through
    /// `@AppStorage` rather than held here, because a layout preference
    /// should outlive the process — unlike `filter`, which is deliberately
    /// per-session.
    enum Layout: String, CaseIterable, Identifiable {
        /// The poster wall: the whole list, filtered and sorted.
        case grid
        /// Shelves — what's on your services, what's coming, what was saved
        /// lately — scrolling sideways, the way a streaming app's home does.
        case browse

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .grid:   return "square.grid.2x2.fill"
            case .browse: return "rectangle.grid.1x2.fill"
            }
        }

        var title: String {
            switch self {
            case .grid:   return String(localized: "Grid", comment: "Watchlist layout option")
            case .browse: return String(localized: "Browse", comment: "Watchlist layout option: shelves of posters that scroll sideways")
            }
        }

        /// Browse orders each shelf itself, so a sort order would have
        /// nothing to act on there.
        var isSortable: Bool { self != .browse }
    }

    // MARK: - State

    var results: [Result]?
    /// What's narrowing the list: services, folders, status, type, genres,
    /// years. Lives on the model so the selection survives across renders,
    /// but is not persisted across launches.
    var filter = WatchlistFilter()
}
