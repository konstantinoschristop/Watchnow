//
//  WatchlistProviderFilterBar.swift
//  Watchnow
//
//  Created by k.christopoulos on 5/12/26.
//

import SwiftUI
import Kingfisher

/// The streaming services on the list as one row of pills: All, then each
/// service the titles in view stream on.
///
/// Took the place of the folder albums at the top of the watchlist. The
/// albums were a large control for the less common question; "what can I
/// watch on Netflix?" is the one people open a watchlist with, and a pill
/// per service answers it in one tap at a third of the height. Folders moved
/// to the title's menu — a service and a collection are different kinds of
/// thing, and one row of both would make a tap mean a different filter
/// depending on where it landed.
///
/// One service at a time: picking another replaces it, picking it again goes
/// back to All. Names and logos, no counts: the posters underneath already
/// say how many there are.
struct WatchlistProviderFilterBar: View {

    let providers: [WatchlistProviderOption]
    let selected: Int?
    /// `nil` is All.
    let onSelect: (Int?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pill(id: nil,
                         title: String(localized: "All", comment: "Watchlist service filter: every saved title"),
                         logoPath: nil)
                        .id(Int?.none)

                    ForEach(providers) { provider in
                        pill(id: provider.id, title: provider.name, logoPath: provider.logoPath)
                            .id(Optional(provider.id))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            // Keeps the lit pill in view; centring clamps to the start of the
            // row, padding and all, so All comes back fully rather than
            // pressed against the edge.
            .onChange(of: selected) { _, selection in
                withAnimation(reduceMotion ? nil : AppMotion.springSoft) {
                    proxy.scrollTo(selection, anchor: .center)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
        // Pills size to their names; past the first accessibility size a
        // single "Amazon Prime Video" pill would fill the screen and the row
        // would stop being a row. Everything it filters to scales freely.
        .artworkTypeClamp()
    }

    private func pill(id: Int?, title: String, logoPath: String?) -> some View {
        let isSelected = selected == id

        return Button {
            onSelect(id)
        } label: {
            HStack(spacing: 6) {
                if id != nil {
                    WatchlistProviderLogo(path: logoPath, name: title, size: 20)
                }
                Text(title)
                    .appFont(14, weight: .semibold, relativeTo: .subheadline)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.leading, id == nil ? 16 : 6)
            .padding(.trailing, id == nil ? 16 : 12)
            .frame(height: 34)
            .background {
                if isSelected {
                    // Slides between pills rather than blinking off one and
                    // on to the next.
                    Capsule(style: .continuous)
                        .fill(Color.accentColor)
                        .matchedGeometryEffect(id: "providerSelection", in: selectionNamespace)
                } else {
                    Capsule(style: .continuous)
                        .fill(Color(.secondarySystemFill))
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PillPressStyle(reduceMotion: reduceMotion))
        .animation(reduceMotion ? nil : AppMotion.springSnappy, value: isSelected)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - WatchlistProviderLogo

/// A service's own mark, as TMDB draws it, or its initial when TMDB has
/// none. Loaded with the same options as the cover badges, so a logo the
/// wall has already shown comes straight out of the cache.
struct WatchlistProviderLogo: View {
    let path: String?
    let name: String
    var size: CGFloat = 20

    var body: some View {
        if let path, !path.isEmpty,
           let url = URL(string: API.Common.imageUrl(imageId: path)) {
            KFImage.url(url)
                .downsampling(size: CGSize(width: 96, height: 96))
                .loadImmediately()
                .loadDiskFileSynchronously()
                .fromMemoryCacheOrRefresh()
                .cacheOriginalImage()
                .fade(duration: AppMotion.quick)
                .placeholder { initial }
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(AppRadius.shape(AppRadius.micro + 1))
                .accessibilityHidden(true)
        } else {
            initial
        }
    }

    private var initial: some View {
        Text(name.prefix(1).uppercased())
            .font(.system(size: size * 0.55, weight: .heavy))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background {
                AppRadius.shape(AppRadius.micro + 1)
                    .fill(Color(.tertiarySystemFill))
            }
            .accessibilityHidden(true)
    }
}

// MARK: - PillPressStyle

/// A small push, for pills and chips — the same spring the covers use,
/// scaled down for a control a fraction of their size.
struct PillPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.7),
                       value: configuration.isPressed)
    }
}
