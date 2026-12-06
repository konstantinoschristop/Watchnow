//
//  WatchlistMenus.swift
//  Watchnow
//
//  Created by k.christopoulos on 5/12/26.
//

import SwiftUI

// MARK: - WatchlistOptionsMenu

/// Layout, order and filter, in one toolbar menu — where Files and Photos
/// keep the same three things.
///
/// Every choice is a system picker, so the current one carries the system's
/// checkmark and the menu looks like every other menu on the phone. The
/// glyph fills in while the list is filtered, as Mail's does, so a list
/// that's showing less than everything says so without opening anything.
struct WatchlistOptionsMenu: View {

    @Binding var layout: WatchlistModel.Layout
    @Binding var sort: WatchlistSortOption
    @Binding var show: WatchlistShowFilter

    var body: some View {
        Menu {
            // A palette, as Files lays out its view styles: the three
            // layouts side by side, the current one highlighted.
            Picker(selection: $layout) {
                ForEach(WatchlistModel.Layout.allCases) { option in
                    Label(option.title, systemImage: option.symbol)
                        .tag(option)
                }
            } label: {
                Text("Layout")
            }
            .pickerStyle(.palette)

            // Browse orders each shelf itself, so it has no sort to offer.
            if layout.isSortable {
                Picker(selection: $sort) {
                    ForEach(WatchlistSortOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                } label: {
                    Label {
                        Text("Sort By", comment: "Watchlist view options: the order titles are shown in")
                    } icon: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }
                .pickerStyle(.menu)
            }

            Picker(selection: $show) {
                ForEach(WatchlistShowFilter.allCases) { option in
                    Label(option.title, systemImage: option.symbol)
                        .tag(option)
                }
            } label: {
                Label {
                    Text("Filter", comment: "Watchlist view options: which titles to show")
                } icon: {
                    Image(systemName: "line.3.horizontal.decrease")
                }
            }
            .pickerStyle(.menu)
        } label: {
            Image(systemName: show == .all
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("View options")
        .accessibilityValue(show == .all ? layout.title : "\(layout.title), \(show.title)")
    }
}

// MARK: - WatchlistFolderMenu

/// The user's folders, as the navigation title's menu — the way Notes and
/// Files switch folders. The title itself names the folder on screen.
///
/// Also where folders are made, renamed, re-iconed and deleted. A menu has
/// room for all of it without taking any of the screen until it's asked
/// for, and the system draws it.
struct WatchlistFolderMenu: View {

    struct Actions {
        let select: (UUID?) -> Void
        let create: () -> Void
        let rename: (Folder) -> Void
        let setSymbol: (Folder, String) -> Void
        let delete: (Folder) -> Void
    }

    let folders: [Folder]
    let selected: UUID?
    let actions: Actions

    private var current: Folder? {
        guard let selected else { return nil }
        return folders.first(where: { $0.id == selected })
    }

    var body: some View {
        Picker(selection: Binding(get: { selected }, set: { actions.select($0) })) {
            Label {
                Text("All Titles", comment: "Watchlist filter: show every saved title")
            } icon: {
                Image(systemName: "tray.full")
            }
            .tag(UUID?.none)

            ForEach(folders) { folder in
                Label(folder.name, systemImage: folder.symbol)
                    .tag(Optional(folder.id))
            }
        } label: {
            Text("Folders", comment: "Watchlist: the user's folders of saved titles")
        }
        .pickerStyle(.inline)

        Section {
            Button(action: actions.create) {
                Label("New folder…", systemImage: "folder.badge.plus")
            }

            if let current {
                Button {
                    actions.rename(current)
                } label: {
                    Label("Rename", systemImage: "pencil")
                }

                Picker(selection: Binding(get: { current.symbol },
                                          set: { actions.setSymbol(current, $0) })) {
                    ForEach(Folder.symbolPresets, id: \.self) { symbol in
                        Label(Folder.symbolName(symbol), systemImage: symbol)
                            .tag(symbol)
                    }
                } label: {
                    Label {
                        Text("Icon", comment: "Watchlist folder menu: choose the folder's icon")
                    } icon: {
                        Image(systemName: current.symbol)
                    }
                }
                .pickerStyle(.menu)

                // No confirmation, as before: deleting a folder only unfiles
                // its titles, it never removes anything from the watchlist.
                Button(role: .destructive) {
                    actions.delete(current)
                } label: {
                    Label("Delete folder", systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - Folder icon names

extension Folder {

    /// Spoken name for an icon choice. The raw symbol name read out as
    /// "moon stars fill", which is the API talking rather than the picture.
    static func symbolName(_ symbol: String) -> String {
        switch symbol {
        case "folder":            return String(localized: "Folder", comment: "Accessibility: name of a folder icon")
        case "film.fill":         return String(localized: "Film", comment: "Accessibility: name of a folder icon")
        case "tv.fill":           return String(localized: "Television", comment: "Accessibility: name of a folder icon")
        case "popcorn.fill":      return String(localized: "Popcorn", comment: "Accessibility: name of a folder icon")
        case "heart.fill":        return String(localized: "Heart", comment: "Accessibility: name of a folder icon")
        case "star.fill":         return String(localized: "Star", comment: "Accessibility: name of a folder icon")
        case "sparkles":          return String(localized: "Sparkles", comment: "Accessibility: name of a folder icon")
        case "moon.stars.fill":   return String(localized: "Night", comment: "Accessibility: name of a folder icon")
        case "flame.fill":        return String(localized: "Flame", comment: "Accessibility: name of a folder icon")
        case "theatermasks.fill": return String(localized: "Theatre masks", comment: "Accessibility: name of a folder icon")
        case "crown.fill":        return String(localized: "Crown", comment: "Accessibility: name of a folder icon")
        case "bolt.fill":         return String(localized: "Bolt", comment: "Accessibility: name of a folder icon")
        default:
            return symbol.replacingOccurrences(of: ".", with: " ")
        }
    }
}
