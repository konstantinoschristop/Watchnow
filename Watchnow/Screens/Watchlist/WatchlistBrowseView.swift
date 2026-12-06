//
//  WatchlistBrowseView.swift
//  Watchnow
//
//  Created by k.christopoulos on 5/12/26.
//

import SwiftUI

/// The watchlist as shelves: what's on your services, what's coming, and
/// what was saved lately.
///
/// The grid is for managing a collection; this is for choosing from it —
/// the question a streaming app's home screen answers, asked of a list the
/// user picked themselves. Every shelf is drawn from the list as it stands
/// (and through the same filters as the grid), and a shelf with nothing on
/// it isn't drawn at all. Which title lands where is decided in
/// `WatchlistFiltering.browseSections`, not here.
struct WatchlistBrowseView<Header: View>: View {

    let sections: [WatchlistBrowseSection]
    let folderProvider: ((Int) -> Folder?)?
    let streamingProvider: (Int) -> SavedProvider?
    let watchedIDs: Set<Int>
    let onMoveToFolder: (Result) -> Void
    let onRemove: (Result) -> Void
    let onToggleWatched: (Result) -> Void
    var namespace: Namespace.ID
    /// Keys the empty state, as on the grid, so one empty state replaces
    /// another as a swap rather than a text edit.
    var contentID: AnyHashable = 0
    var emptyState: AnyView? = nil
    @ViewBuilder var header: () -> Header

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            header()

            if sections.isEmpty, let emptyState {
                emptyState
                    .padding(.top, 40)
                    .id(contentID)
                    .transition(reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .offset(y: 10)))
            } else {
                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(sections) { section in
                        WatchlistCarouselSection(section: section,
                                                 folderProvider: folderProvider,
                                                 streamingProvider: streamingProvider,
                                                 watchedIDs: watchedIDs,
                                                 onMoveToFolder: onMoveToFolder,
                                                 onRemove: onRemove,
                                                 onToggleWatched: onToggleWatched,
                                                 namespace: namespace,
                                                 reduceMotion: reduceMotion)
                            .transition(.opacity)
                    }
                }
                .padding(.top, 8)
                .animation(reduceMotion ? nil : AppMotion.springSoft, value: sections)

                InlineBannerSection()
                    .padding(.top, 24)
            }
        }
        // Same clamp as the grid, for the same reason: a shelf is a fixed
        // number of covers across, and every cover opens a details screen
        // that scales without a ceiling.
        .artworkTypeClamp()
    }
}

// MARK: - WatchlistCarouselSection

/// One shelf: a compact heading and a row of covers that scrolls sideways.
struct WatchlistCarouselSection: View {

    let section: WatchlistBrowseSection
    let folderProvider: ((Int) -> Folder?)?
    let streamingProvider: (Int) -> SavedProvider?
    let watchedIDs: Set<Int>
    let onMoveToFolder: (Result) -> Void
    let onRemove: (Result) -> Void
    let onToggleWatched: (Result) -> Void
    var namespace: Namespace.ID
    let reduceMotion: Bool

    /// A little narrower than a grid cover, so the third cover is cut by
    /// the screen edge on every phone — the cue that the shelf scrolls.
    @ScaledMetric(relativeTo: .caption) private var coverWidth: CGFloat = 112

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(section.items, id: \.self) { result in
                        WatchlistPosterCell(result: result,
                                            transitionID: CardID(shelf: section.kind, titleID: result.id ?? 0),
                                            folder: result.id.flatMap { id in folderProvider?(id) },
                                            provider: result.id.flatMap(streamingProvider),
                                            isWatched: watchedIDs.contains(result.id ?? -1),
                                            namespace: namespace,
                                            reduceMotion: reduceMotion,
                                            onMoveToFolder: { onMoveToFolder(result) },
                                            onRemove: { onRemove(result) },
                                            onToggleWatched: { onToggleWatched(result) })
                            .frame(width: coverWidth)
                            .transition(reduceMotion
                                        ? .opacity
                                        : .scale(scale: 0.86).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                .scrollTargetLayout()
                .animation(reduceMotion ? nil : AppMotion.springSoft, value: section.items)
            }
            // Covers settle on a cover's edge rather than wherever the
            // finger let go, as a streaming app's rows do.
            .scrollTargetBehavior(.viewAligned)
            // The covers' drop shadows run past the row's bounds.
            .scrollClipDisabled()
        }
    }

    /// Editorial rather than shouted: a headline-weight title and a quiet
    /// count, not the feed's 25pt section headers. These shelves sit one
    /// after another down a single screen, and big headings would turn it
    /// into a stack of banners with posters in between.
    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(section.kind.title)
                .appFont(17, weight: .bold, relativeTo: .headline)
                .foregroundStyle(.primary)
            Text(section.items.count, format: .number)
                .appFont(13, weight: .medium, relativeTo: .footnote)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// A cover's zoom identity on a shelf. A title can sit on two shelves
    /// at once, and the zoom into details has to come from the one that was
    /// tapped — keyed on the title alone it came from either.
    private struct CardID: Hashable {
        let shelf: WatchlistBrowseSection.Kind
        let titleID: Int
    }
}
