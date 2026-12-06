//
//  BottomCard.swift
//  Watchnow
//
//  Created by k.christopoulos on 5/8/21.
//

import SwiftUI
import Kingfisher

/// Standard poster card used in the non-trending sections on the home
/// screen (Most Watched, Coming Soon, Fresh Episodes, …).
///
/// Replaces the older "poster with a dark gradient + title written over it"
/// look with a cleaner stack: crisp poster up top, title + meta row in a
/// dedicated text strip below. The poster stays uncluttered (so cover art
/// actually reads), and the meta strip surfaces year and rating that used
/// to be hidden under the gradient.
struct BottomCard: View {
    var content: Result
    var screenType: ScreenTypes
    /// Shared by every card in the feed and by the details screen it opens,
    /// so the zoom transition has a namespace both ends can match on.
    var namespace: Namespace.ID
    /// The feed row this card sits in. Part of the zoom's source ID, because
    /// the same title can appear in more than one row — see
    /// `CardTransitionID`. Nil outside the home feed.
    var section: ViewSections? = nil
    /// Opens the details screen. A plain closure rather than a
    /// `NavigationLink`, because a link inside a `List` row draws a system
    /// disclosure chevron beside every card — see `ContentMainView`.
    var onSelect: (Result) -> Void

    private let posterHeight: CGFloat = 175
    private let posterCornerRadius: CGFloat = 12

    var body: some View {
        Button {
            onSelect(content)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                poster
                metadata
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .matchedTransitionSource(id: CardTransitionID(content, in: section), in: namespace)
    }

    // MARK: - Poster

    private var poster: some View {
        PosterImage(
            url: content.getPosterURL(),
            width: 260,
            height: 390,
            cornerRadius: posterCornerRadius
        )
        .frame(height: posterHeight)
        .clipShape(RoundedRectangle(cornerRadius: posterCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: posterCornerRadius, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 0.5)
        )
        // Behind, not after: see `PosterImage.shadowLayer` for why a shadow
        // applied on top of the clipped poster costs an offscreen pass per
        // card per frame.
        .background(
            RoundedRectangle(cornerRadius: posterCornerRadius, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
        )
    }

    // MARK: - Metadata

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(content.getResultTitle())
                .appFont(12, weight: .semibold, relativeTo: .caption)
                .foregroundColor(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            metaRow
        }
    }

    /// Rating chip + release year (or day — see `dateString`), separated by
    /// a dot. Both components are rendered conditionally so a missing rating
    /// or missing date collapses cleanly instead of leaving a floating
    /// separator.
    @ViewBuilder
    private var metaRow: some View {
        let date = dateString
        let ratingText = rating.map(\.ratingText)

        if ratingText != nil || date != nil {
            HStack(spacing: 5) {
                if let ratingText {
                    HStack(spacing: 2) {
                        Image(systemName: "star.fill")
                            .appFont(9, weight: .semibold, relativeTo: .caption2)
                            .foregroundColor(RatingStyle.tint(for: rating))
                        Text(ratingText)
                            .appFont(10, weight: .semibold, relativeTo: .caption2)
                            .foregroundColor(.secondary)
                    }
                }
                if ratingText != nil, date != nil {
                    Text("•")
                        .appFont(10, relativeTo: .caption2)
                        .foregroundColor(.secondary.opacity(0.6))
                }
                if let date {
                    Text(date)
                        .appFont(10, weight: .medium, relativeTo: .caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var rating: Double? {
        guard let rating = content.vote_average, rating > 0 else { return nil }
        return rating
    }

    /// `getReleaseDate(addSeparator: false)` already returns just the year
    /// (the backing implementation drops the `-MM-DD` suffix) or `""` when
    /// there is no release date. The empty-string guard keeps a bare `•`
    /// from rendering next to an orphaned rating.
    private var yearString: String? {
        let raw = content.getReleaseDate(addSeparator: false)
        return raw.isEmpty ? nil : raw
    }

    /// The day rather than the year on rows about what's still to come —
    /// "Dec 18" is the thing to know about a film that isn't out. Read and
    /// written in UTC, since a release day has no time zone to shift it.
    ///
    /// Only for a day still ahead. TMDB's upcoming list can carry a film's
    /// first release elsewhere — already past — while the one in the user's
    /// country is yet to come, and "Oct 16" under Coming Soon reads as a
    /// mistake. The year makes no such claim.
    private var dateString: String? {
        guard section?.showsReleaseDay == true,
              let day = content.releaseDay,
              day > ReleaseDay.key(for: Date(), calendar: .current),
              let date = try? Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
        else { return yearString }
        return date.formatted(Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day())
    }
}

// MARK: - RatingStyle

/// Shared rating presentation used by `TopCard`, `BottomCard`, and the
/// search list row so a "7.8" looks the same everywhere it appears.
///
/// Tint follows a three-band ramp: gold for 8+, the regular orange for
/// 6.5–8, and a muted gray for anything lower. Draws the eye toward the
/// genuinely-great titles without turning the list into a traffic light.
///
/// Lives in this file (rather than a standalone file) so it rides along
/// with a view that's already in the Xcode target — no project changes
/// needed to pick it up.
enum RatingStyle {
    static func tint(for rating: Double?) -> Color {
        guard let rating, rating > 0 else { return .gray }
        switch rating {
        case 8.0...:     return Color(red: 0.98, green: 0.76, blue: 0.23) // warm gold
        case 6.5..<8.0:  return .orange
        default:         return Color.gray.opacity(0.85)
        }
    }
}
