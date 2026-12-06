//
//  WatchlistGridView.swift
//  Watchnow
//
//  Created by k.christopoulos on 31/8/26.
//

import SwiftUI
import Kingfisher

/// Poster-wall presentation of the watchlist.
///
/// A row list shows one title per screen-width row, which spends most of
/// the screen on an overview snippet nobody re-reads for something they
/// already chose to save. A saved list is a collection, and a collection
/// is recognised by its covers — three across puts a dozen titles in view
/// at once and makes the screen look like a shelf rather than a queue.
struct WatchlistGridView<Header: View>: View {

    let items: [Result]
    /// Resolves a title's folder for the corner badge. `nil` while a single
    /// folder is the filter, where every badge would say the same thing.
    let folderProvider: ((Int) -> Folder?)?
    /// Resolves the service a title streams on, for the cover badge.
    ///
    /// Injected rather than read per cell: `WatchlistManager.providers` is a
    /// `@UserDefault`, so every access decodes the whole dictionary. Reading
    /// it from inside a cell would put one full `JSONDecoder` pass per cover
    /// per render — the same cost the watchlist already paid once for
    /// `savedAll` and stopped paying.
    let streamingProvider: ((Int) -> SavedProvider?)?
    let onMoveToFolder: (Result) -> Void
    let onRemove: (Result) -> Void
    /// Ids already watched. Passed in as a set for the same reason
    /// `streamingProvider` is injected: `WatchedStore` is a `@UserDefault`,
    /// so asking it per cell would decode the whole table once per cover
    /// per render.
    var watchedIDs: Set<Int> = []
    var onToggleWatched: ((Result) -> Void)?

    var namespace: Namespace.ID
    /// Identity for the poster wall alone. Changing it swaps the covers as
    /// one unit while leaving the header untouched — keying the whole
    /// scroll view instead tore the folder picker down and rebuilt it on
    /// every folder change, which read as the screen jumping.
    var contentID: AnyHashable = 0
    /// Shown in place of the wall when the active folder has nothing in
    /// it. Rendered inside this scroll view rather than by the caller, so
    /// the header sits at exactly the same height either way.
    var emptyState: AnyView? = nil
    /// Scrolls with the grid rather than sitting pinned above it. Supplied
    /// by the caller so this view doesn't need to know it's a folder picker.
    @ViewBuilder var header: () -> Header

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Three across. Two makes the posters bigger than the artwork can
    /// carry at typical TMDB resolutions; four drops the titles below a
    /// readable size on a 6.1" phone.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
    }

    var body: some View {
        ScrollView {
            header()

            // The wall is *not* keyed on the active folder.
            //
            // It used to be: `.id(contentID)` made a folder change one clean
            // content swap instead of dozens of cells animating past each
            // other. But a swap is a teardown — every cover is destroyed and
            // rebuilt, which is exactly what it looked like, and covers the
            // two folders share get re-fetched and re-faded for no reason.
            //
            // Letting the `ForEach` diff instead means shared covers simply
            // move to their new positions while the rest fade in and out.
            // That only became viable once `Result` hashed on `id` alone —
            // before that a cell's identity changed with any field, so the
            // diff had nothing stable to match on.
            //
            // The empty state is still a swap, because it genuinely is one.
            Group {
                if items.isEmpty, let emptyState {
                    emptyState
                        .padding(.top, 40)
                        .id(contentID)
                        .transition(reduceMotion
                                    ? .opacity
                                    : .opacity.combined(with: .offset(y: 10)))
                } else {
                    wall
                }
            }

            if !items.isEmpty {
                InlineBannerSection()
                    .padding(.top, 20)
            }
        }
        // Three covers across is the whole point of this layout, and past the
        // first accessibility size a two-line title no longer fits beside
        // two neighbours without the grid collapsing to one column. Capped
        // here rather than everywhere: tapping any cover opens a details
        // screen that scales without a ceiling, so nothing is unreachable.
        .artworkTypeClamp()
    }

    private var wall: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            ForEach(items, id: \.self) { result in
                WatchlistPosterCell(result: result,
                                    folder: folder(for: result),
                                    provider: provider(for: result),
                                    isWatched: watchedIDs.contains(result.id ?? -1),
                                    namespace: namespace,
                                    reduceMotion: reduceMotion,
                                    onMoveToFolder: { onMoveToFolder(result) },
                                    onRemove: { onRemove(result) },
                                    onToggleWatched: { onToggleWatched?(result) })
                    // Covers that leave collapse into themselves rather than
                    // blinking out, so a folder change reads as the wall
                    // re-sorting rather than reloading.
                    .transition(reduceMotion
                                ? .opacity
                                : .scale(scale: 0.86).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        // Drives the insert/remove/move diff. The caller also wraps the
        // filter change in `withAnimation`; this makes the grid animate its
        // own reflow even when the array changes some other way — a removal
        // from the context menu, or an iCloud merge landing.
        .animation(reduceMotion ? nil : AppMotion.springSoft, value: items)
    }

    private func folder(for result: Result) -> Folder? {
        guard let folderProvider, let id = result.id else { return nil }
        return folderProvider(id)
    }

    private func provider(for result: Result) -> SavedProvider? {
        guard let streamingProvider, let id = result.id else { return nil }
        return streamingProvider(id)
    }
}

// MARK: - WatchlistPosterCell

/// One title in the poster wall: cover, name, and a compact meta line.
///
/// Also the cover on Browse's shelves, at a fixed width there, so a title
/// looks, opens and long-presses the same way in every layout.
struct WatchlistPosterCell: View {

    let result: Result
    /// What the zoom into details is keyed on. The title's id on the wall,
    /// where each title appears once; on Browse a title can sit on two
    /// shelves, and the zoom has to come from the cover that was tapped.
    var transitionID: AnyHashable? = nil
    let folder: Folder?
    let provider: SavedProvider?
    let isWatched: Bool
    var namespace: Namespace.ID
    let reduceMotion: Bool
    let onMoveToFolder: () -> Void
    let onRemove: () -> Void
    let onToggleWatched: () -> Void

    @State private var confirmingRemove = false
    /// Two lines of the 12pt title, tracking the reader's text size.
    @ScaledMetric(relativeTo: .caption) private var titleBoxHeight: CGFloat = 32

    private let cornerRadius: CGFloat = AppRadius.card

    private var zoomID: AnyHashable {
        transitionID ?? AnyHashable(result.id ?? 0)
    }

    var body: some View {
        NavigationLink {
            let model = ContentDetailsModel(screenType: result.inferredScreenType, result: result)
            let vm = ContentDetailsViewModel(model: model)
            ContentDetailsView(detailsViewModel: vm)
                .navigationTransition(.zoom(sourceID: zoomID, in: namespace))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                poster
                title
                metaLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(PosterPressStyle(reduceMotion: reduceMotion))
        .matchedTransitionSource(id: zoomID, in: namespace)
        // A cover has no edges to swipe, so its actions live in a
        // long-press menu: watched, folder, remove.
        .contextMenu {
            Button {
                onToggleWatched()
            } label: {
                Label(isWatched ? "Mark as unwatched" : "Mark as watched",
                      systemImage: isWatched ? "arrow.uturn.backward" : "checkmark.circle")
            }
            Button {
                onMoveToFolder()
            } label: {
                Label("Move to Folder", systemImage: "folder")
            }
            Button(role: .destructive) {
                confirmingRemove = true
            } label: {
                Label("Remove from Watchlist", systemImage: "bookmark.slash")
            }
        }
        .confirmationDialog(Text("Remove \(result.getResultTitle()) from your Watchlist?"),
                            isPresented: $confirmingRemove,
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) { onRemove() }
            Button("Cancel", role: .cancel) { }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityHint("Opens details")
    }

    // MARK: Poster

    /// The cover, in a box whose size does not depend on the cover.
    ///
    /// The aspect ratio is carried by the `Rectangle` underneath and the
    /// artwork is layered on top, rather than the other way round. Putting
    /// `.aspectRatio` on the image itself looked equivalent but wasn't: an
    /// unloaded `KFImage` reports a zero ideal size, and in a `LazyVGrid`
    /// cell — where the proposed height is unspecified — `.fit` has nothing
    /// to derive a height from, so the whole tile collapsed to nothing
    /// until the art decoded and then snapped open. A shape accepts any
    /// proposal, so the slot is the right size from the first frame whether
    /// the image arrives in 20ms, in two seconds, or never.
    ///
    /// Drawn with `KFImage` directly rather than through `PosterImage`
    /// because that wrapper hardcodes `.fit`, which letterboxes the covers
    /// TMDB doesn't crop to exactly 2:3 — the same reason `ResultRow`
    /// bypasses it.
    private var poster: some View {
        Rectangle()
            .fill(Color(.tertiarySystemFill))
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                KFImage.url(result.getResultPosterURL())
                    .downsampling(size: CGSize(width: 320, height: 480))
                    .loadImmediately()
                    .fromMemoryCacheOrRefresh()
                    .cacheOriginalImage()
                    .fade(duration: 0.25)
                    .placeholder { placeholderArt }
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
            }
            .overlay(alignment: .topLeading) { typeBadge }
            .overlay(alignment: .topTrailing) { folderBadge }
            .overlay(alignment: .bottomLeading) { providerBadge }
            .overlay(alignment: .bottomTrailing) { watchedBadge }
            // Dimmed rather than desaturated. A wall of grey covers is hard
            // to read past, and "done" is a state worth showing without
            // making the artwork look broken.
            .opacity(isWatched ? 0.6 : 1)
            .shadow(color: .black.opacity(0.28), radius: 5, y: 3)
    }

    /// Marks a cover as already seen. Paired with the dim above rather than
    /// standing alone, so it reads at a glance in a three-across wall where
    /// the glyph itself is barely 16pt.
    @ViewBuilder
    private var watchedBadge: some View {
        if isWatched {
            Image(systemName: "checkmark.circle.fill")
                .appFont(15, weight: .semibold, relativeTo: .footnote)
                .foregroundStyle(.white, Color.accentColor)
                .padding(5)
                .accessibilityHidden(true)
        }
    }

    /// Stand-in for a cover that hasn't arrived — or never will, for the
    /// handful of titles TMDB has no artwork for. A type glyph rather than
    /// a bare grey tile, so a permanently missing poster reads as "no
    /// artwork" instead of as a broken cell.
    private var placeholderArt: some View {
        Image(systemName: typeSymbol)
            .appFont(24, weight: .light, relativeTo: .title2)
            .foregroundStyle(.secondary)
    }

    /// Movie or series, as a glyph on the cover itself.
    ///
    /// The meta line below already says which it is, but in a wall of
    /// covers that line is 11pt and easy to skip — you end up reading each
    /// cell to sort the films from the shows. On the artwork it registers
    /// without reading.
    ///
    /// Same neutral treatment as the folder badge, and sitting in the
    /// opposite corner, so the two read as a matched pair of markers rather
    /// than competing for attention. White on a dark scrim rather than a
    /// tint, because poster art is arbitrary and a translucent colour would
    /// land on anything from black to white.
    private var typeBadge: some View {
        Image(systemName: typeSymbol)
            .appFont(9, weight: .bold, relativeTo: .caption2)
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background {
                Circle().fill(.black.opacity(0.55))
            }
            .overlay {
                Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5)
            }
            .padding(5)
            .accessibilityHidden(true)
    }

    /// Which folder this title is filed in, as a glyph in the cover's
    /// corner. Only drawn in the "All" view — the caller passes `nil`
    /// inside a folder, where every badge would be identical.
    @ViewBuilder
    private var folderBadge: some View {
        if let folder {
            Image(systemName: folder.symbol)
                .appFont(9, weight: .bold, relativeTo: .caption2)
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background {
                    Circle().fill(.black.opacity(0.55))
                }
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5)
                }
                .padding(5)
        }
    }

    /// The service this title is available on, as its own logo in the
    /// cover's lower corner.
    ///
    /// Answers the question a watchlist is actually for — "can I watch this
    /// tonight, and where?" — without opening anything. A brand mark does
    /// that faster than any label could, which is the whole reason to spend
    /// space on the artwork.
    ///
    /// Absent means we haven't looked yet, never "unavailable", so a blank
    /// corner claims nothing. Rentals are marked with a small glyph rather
    /// than shown identically to a subscription — the badge has to mean what
    /// it looks like it means.
    ///
    /// Sits on an opaque white plate: provider logos are drawn for light
    /// backgrounds and several are near-black, so they vanish on a dark
    /// poster without one. The plate carries its own border and drop shadow
    /// because it has to read against arbitrary artwork — anything from a
    /// black one-sheet to a white one.
    @ViewBuilder
    private var providerBadge: some View {
        if let provider {
            HStack(spacing: 3) {
                providerMark(provider)

                if provider.availability == .rent {
                    // Marks "you pay for this one" without a word of copy.
                    Image(systemName: "creditcard.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 3)
                }
            }
            .padding(3)
            .background {
                AppRadius.shape(AppRadius.small)
                    .fill(.white)
            }
            .overlay {
                AppRadius.shape(AppRadius.small)
                    .strokeBorder(.black.opacity(0.18), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
            .padding(6)
            .accessibilityHidden(true)
        }
    }

    /// The logo, or the service's initial when there is no artwork for it.
    /// A named fallback beats an empty plate, which reads as a broken image.
    @ViewBuilder
    private func providerMark(_ provider: SavedProvider) -> some View {
        if let path = provider.logoPath, !path.isEmpty,
           let url = URL(string: API.Common.imageUrl(imageId: path)) {
            KFImage.url(url)
                .downsampling(size: CGSize(width: 96, height: 96))
                .loadImmediately()
                .loadDiskFileSynchronously()
                .fromMemoryCacheOrRefresh()
                .cacheOriginalImage()
                .fade(duration: AppMotion.quick)
                .placeholder { providerInitial(provider) }
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .clipShape(AppRadius.shape(AppRadius.micro))
        } else {
            providerInitial(provider)
        }
    }

    private func providerInitial(_ provider: SavedProvider) -> some View {
        Text(provider.name.prefix(1).uppercased())
            .font(.system(size: 13, weight: .heavy))
            .foregroundStyle(.black.opacity(0.7))
            .frame(width: 22, height: 22)
    }

    // MARK: Text

    private var title: some View {
        Text(result.getResultTitle())
            .appFont(12, weight: .semibold, relativeTo: .caption)
            .foregroundStyle(.primary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            // Reserves both lines up front so cells with one-line titles
            // don't sit higher than their neighbours in the same row.
            // Scaled, not fixed: at 32pt flat the second line was clipped
            // as soon as the text grew at all, which turned a reserved box
            // into a truncation box.
            .frame(height: titleBoxHeight, alignment: .top)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Media type + year + rating, compressed to one line. The type is a
    /// glyph rather than the row view's "MOVIE"/"TV SERIES" pill — at this
    /// width the pill would consume the whole line on its own.
    ///
    /// Titles saved by older builds (and anything arriving through iCloud
    /// from one) carry only id, name, type and poster path — no date, no
    /// score. Falling back to the type spelled out keeps those cells from
    /// showing a lone unexplained glyph floating under the title.
    private var metaLine: some View {
        HStack(spacing: 4) {
            Image(systemName: typeSymbol)
                .appFont(9, weight: .semibold, relativeTo: .caption2)
                .foregroundStyle(.secondary)

            if hasFacts {
                if !year.isEmpty {
                    Text(year)
                        .appFont(11, relativeTo: .caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if let rating {
                    if !year.isEmpty {
                        Text("·")
                            .appFont(11, relativeTo: .caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Image(systemName: "star.fill")
                        .appFont(8, relativeTo: .caption2)
                        .foregroundStyle(.yellow)
                    Text(rating)
                        .appFont(11, relativeTo: .caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } else {
                Text(typeLabel)
                    .appFont(11, relativeTo: .caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
    }

    /// Media kind for everything this cell draws.
    ///
    /// `getMediaType()` is the wrong source here: it answers "Actor" for any
    /// result with no `media_type`, which is exactly the shape of a title
    /// saved by a build before that field was stamped on save. A saved film
    /// then wore a person glyph on its cover, in its meta line and in its
    /// placeholder art. `inferredScreenType` reads the same signals the
    /// watchlist's own membership checks use, and the watchlist never holds
    /// a person to begin with.
    private var typeSymbol: String {
        result.inferredScreenType == .tv ? "tv.fill" : "film.fill"
    }

    private var typeLabel: String {
        result.inferredScreenType == .tv
            ? String(localized: "mediaType.series", defaultValue: "Series", comment: "Media type label on one title (singular): a TV series. Shown in capitals on badges.")
            : String(localized: "Movie", comment: "Media type label")
    }

    private var hasFacts: Bool {
        !year.isEmpty || rating != nil
    }

    private var year: String {
        result.getReleaseDate(addSeparator: false)
    }

    /// Hidden when TMDB has no votes yet — "0.0" reads as a terrible film
    /// rather than as an unrated one.
    private var rating: String? {
        guard let average = result.vote_average, average > 0 else { return nil }
        return average.ratingText
    }

    private var accessibilityDescription: String {
        var parts = [result.getResultTitle(), typeLabel]
        if !year.isEmpty { parts.append(year) }
        if let rating { parts.append(String(localized: "rated \(rating)", comment: "Accessibility, part of a list: the title's rating")) }
        if let provider {
            parts.append(provider.availability == .rent
                         ? String(localized: "rent on \(provider.name)", comment: "Accessibility, part of a list: where to rent the title")
                         : String(localized: "streaming on \(provider.name)", comment: "Accessibility, part of a list: where the title streams"))
        }
        if let folder { parts.append(String(localized: "in \(folder.name)", comment: "Accessibility, part of a list: the watchlist folder holding the title")) }
        // The badge and the dim are both purely visual, so without this a
        // VoiceOver user has no way to tell a watched cover from an unwatched
        // one.
        if isWatched { parts.append(String(localized: "watched", comment: "Accessibility, part of a list: the user has watched the title")) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - PosterPressStyle

/// Spring push on the cover. A `ButtonStyle` rather than a gesture so it
/// composes with `NavigationLink` without competing with the scroll view's
/// own recognisers.
private struct PosterPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.7),
                       value: configuration.isPressed)
    }
}
