//
//  DuoLayout.swift
//  Watchnow
//
//  Layout facts for iPhone Duo, read from geometry the way Apple asks: the
//  size class, the safe area and the fold's reserved region, never the
//  hinge or the model. Every other iPhone runs this app in portrait at
//  compact width with nothing in its side safe areas, so on them all of
//  this comes out empty and nothing changes. See docs/iphone-duo/PLAN.md.
//

import SwiftUI

/// The safe area Duo's side column takes: the status bar, toolbar and tab
/// bar move into a column on the right edge of the outer display, and of
/// the inner display held in landscape. Zero everywhere else.
struct SideColumnInsets: Equatable {
    var leading: CGFloat = 0
    var trailing: CGFloat = 0

    init(leading: CGFloat = 0, trailing: CGFloat = 0) {
        self.leading = leading
        self.trailing = trailing
    }

    init(_ insets: EdgeInsets) {
        self.init(leading: insets.leading, trailing: insets.trailing)
    }

    var isPresent: Bool { leading > 0 || trailing > 0 }

    /// The horizontal edges a view runs under to fill the column. None when
    /// there's no column, so the modifier taking it is a no-op on iPhone.
    var edges: Edge.Set { isPresent ? .horizontal : [] }
}

/// Widths for a page's sections on the inner display, where at full width
/// they would stretch: the page stays one column, its picture and its rows
/// using the whole width while text and controls keep to a measure.
struct WideContentWidths: Equatable {
    /// Cards and text: a width that reads well. In the leading half while
    /// the phone is folded like a book, so nothing sits on the fold.
    var readable: CGFloat
    /// A row of buttons: kept in the leading half, clear of the fold
    /// whether or not the phone is folded, so they don't move as it bends.
    var controls: CGFloat

    private static let measure: CGFloat = 600

    /// Nil at compact width — every iPhone, and Duo's outer display.
    static func resolve(_ proxy: GeometryProxy,
                        sizeClass: UserInterfaceSizeClass?) -> WideContentWidths? {
        guard sizeClass == .regular else { return nil }
        let width = proxy.size.width
        if #available(iOS 27.1, *),
           let fold = proxy.reservedRegions(kind: .division, options: .includeInactive)
               .first(where: { $0.frame.height > $0.frame.width }),
           fold.frame.minX > width * 0.3 {
            let leadingHalf = fold.frame.minX - fold.margins.leading
            return WideContentWidths(readable: fold.isActive ? leadingHalf : min(measure, width),
                                     controls: leadingHalf)
        }
        return WideContentWidths(readable: min(measure, width), controls: min(440, width))
    }
}

extension View {
    /// Brings content back out from under the side column, after its
    /// container has run under it to fill the screen. Zero padding, so no
    /// change, where there is no column.
    func sideColumnPadding(_ insets: SideColumnInsets) -> some View {
        padding(EdgeInsets(top: 0, leading: insets.leading, bottom: 0, trailing: insets.trailing))
    }

    /// No wider than `width`, set at the leading edge. Without a width —
    /// every iPhone — the frames only centre the view across the width, as
    /// the stack it sits in already does.
    func wideContentWidth(_ width: CGFloat?) -> some View {
        frame(maxWidth: width ?? .infinity)
            .frame(maxWidth: .infinity, alignment: width == nil ? .center : .leading)
    }
}

extension EnvironmentValues {
    /// iPhone Duo's side column is beside the page, so a carousel that
    /// normally draws past its edges (for its cards' shadows) must stop at
    /// its own, or its cards slide under the column's buttons.
    @Entry var clipsCarouselsToColumn = false
}
