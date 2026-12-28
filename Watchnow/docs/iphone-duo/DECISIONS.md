# iPhone Duo support: decision log

Every non-obvious decision, so a future session can pick this up cold. Newest at the bottom.
Format: **D-n · date · decision · why · status.**

Status legend: `proposed` (needs the owner's yes) · `accepted` · `superseded` · `rejected`.

---

## D-1 · 2026-12-12 · Start a fresh branch; port from `iphone-duo` instead of rebasing it

`iphone-duo` sits on 2.3. A trial merge into `watchlist-providers` conflicts in 9 files: about 1,100 lines,
with WatchlistView and MenuFeaturedView over 400 each. Even with the text resolved, it would not compile:
Watchlist list mode and `FolderAlbumRow` are gone, and four new pushes bypass its `Route` enum. The screens
it touched most were redesigned in 2.4 and after, so most of those hunks would be rewritten anyway.

Proposal:
- Branch fresh from `main` after `watchlist-providers` merges.
- Port the self-contained pieces (`AdaptiveLayout`, `CardZoom`, the ad resize, toolbar labels, Details
  pieces, Movie Night, Search start, `RoutingTests`) file by file.
- Redo the redesigned screens on the new code.
- Leave the `watchnow-header` tool, its 31 MB of `.mov` files and the committed `xcuserstate` out of the app history.
- Keep `iphone-duo` read-only until Duo support ships, then delete it.

**Status: accepted 2026-12-12 by the owner.**

## D-2 · 2026-12-12 · Drop v1's `hasHinge` kill switch; gate on size class, side insets and reserved regions

v1 ANDed `hasHinge` into every Duo gate so that the old path was "provably" taken on other iPhones. Apple
now says the hinge is "for input and effects, never for layout", and that there is "intentionally no API"
to tell the displays apart. The gate also adds nothing. The app is portrait-only on iPhone, so no current
iPhone can report regular width, a side inset or a division region. The regression harness (Phase 0)
provides the proof v1 wanted from the kill switch, without depending on when `onHingeChange` first fires.

**Status: proposed.**

## D-3 · 2026-12-12 · Inner-display navigation: keep the tab bar, add two columns and split views; sidebar later, if at all

Apple offers three patterns for the inner display:
- split list + detail (Mail)
- two columns (Music)
- tab bar as sidebar (Health), which Apple says "isn't for every app" and suits information-dense apps

The iPad TV app uses a sidebar, but nothing public shows the Duo TV app doing so.

Proposal:
- Keep the system tab bar. It sits in the side column in landscape and at the bottom in portrait.
- Details gets two columns. Watchlist and Search results get list + detail.
- Revisit `.sidebarAdaptable` (Watchlist folders and streaming services as sections, like the iPad TV app)
  only after Step 2 ships. Until then it would be a second navigation model on top of the routing refactor.

**Status: accepted 2026-12-12 by the owner.** If the owner wants the TV-app sidebar in Step 2, it becomes Phase 4 item 5.

## D-4 · 2026-12-12 · Release in two steps: "Duo-safe" first, "Made for iPhone Duo" second

Any build made with the iOS 27.1+ SDK runs edge to edge on Duo with vertical bars; there is no opt-in. We
build with Xcode 27.2, and 2.4 was built with 27.2 (confirmed 2026-12-12), so it is live in full Duo
mode today. So every release
until Duo work lands ships the stretched layout to Duo owners.

- Step 1 (Phases 0–2 plus the cheap Phase 3 fixes) rides with the next regular release.
- Step 2 (two-column Details, split views, screenshots) follows as its own release.

**Status: accepted 2026-12-12 by the owner.**

## D-5 · 2026-12-12 · Outer display stays portrait-only for now

Apple suggests supporting landscape on the outer display, because people stand the phone up like a tent.
The outer display honours our portrait lock, so it is a choice. Unlocking it would mean landscape support
on every iPhone too, since the plist key is shared and there is no Duo idiom. That is a product change far
outside Duo scope.

**Status: proposed.** Revisit if reviews or users ask for it.

## D-6 · 2026-12-12 · Submit Duo screenshots with Step 2, not Step 1

The screenshots earn the "made for iPhone Duo" badge and are required from April 2027. Whether that covers
all apps or only 27.1-SDK builds is disputed. Badging a release that still shows stretched layouts in places
would set the wrong expectation, so they go with Step 2. Sizes: outer 1398 × 2034, inner 2007 × 2853.
They go through the existing `fastlane deliver` set-up.

**Status: proposed.** If Step 2 slips past March 2027, ship screenshots of what Step 1 has instead.

## D-7 · 2026-12-12 · Docs live at `Watchnow/docs/iphone-duo/`; v1 is superseded

This matches `docs/retention-release/` and `docs/watchnow-plus/`. v1 (`docs/iphone-duo-plan.md`, repo
root, `iphone-duo` branch only) stays where it is as history. It is referenced from PLAN.md, not copied.

**Status: proposed** (reversible in one `git mv`).

## D-8 · 2026-12-12 · Home hero runs under the side column

Owner's request, from a Device Hub screenshot of the inner display in landscape. This is Apple's own
pattern for Duo: a full-width background, with every control kept in the inset area.

How it works:
- On Duo, the feed `List` ignores the horizontal safe area. Every row except the hero pads itself back out
  of the column (`sideColumnPadding`).
- The hero's copy keeps the same padding, so it stays centred on the usable width.
- A shade runs down the trailing edge behind the status bar.
- The system draws its own glass behind the time and battery.
- On iPhone the side insets are 0, so every one of these is a no-op.

Code: `Helpers/DuoLayout.swift`, `ContentMainView`, `MenuFeaturedView`.

Not yet done: the loading skeleton still stops at the column, so the hero widens when the feed lands.

**Status: built, awaiting the owner's review** (screenshot sent 2026-12-12).

## D-9 · 2026-12-12 · Details on the inner display: wide hero, full-width rows, one column

**First take, rejected by the owner.** Two columns split at the fold:
- left: hero, actions, Coach, where to watch, synopsis
- right: seasons, cast, reviews, more like this, about

What went wrong:
- The hero was squeezed into half the width, a tight crop with the title as a wrapped block.
- The right half started bare next to it.
- The columns ended at different heights.
- The cast row ran under the side column's buttons.

**Second take, the owner's pick from three options (2026-12-12).** It follows the Apple TV app on iPad:
- **Hero:** full width, running under the side column as on the Movies tab. It sizes from its copy, not
  its width, so it becomes a wide ~280 pt banner.
- **Buttons:** a compact group at the leading edge (`WideContentWidths.controls`), kept in the leading
  half so they stay clear of the fold whether or not the phone is bent.
- **Coach, where to watch, synopsis, about:** a 600 pt reading width at the leading edge (`readable`).
  That drops to the leading half while the fold is active (book pose), so nothing sits on it.
- **Rows (seasons, cast, reviews, more like this):** the full width, clipped where the side column starts
  (`clipsCarouselsToColumn`), so cards don't slide under its buttons. Reviews show two at a time once
  the row is wider than 600 pt.
- **Bell and share:** two standard, titled toolbar items whenever there's a side column, so they stack
  down it. Their state handling moved from the toolbar item onto the page.

All of it hangs off the side-column safe area and the regular size class, so every modifier is a no-op
on iPhone. The page is the original `VStack(spacing: 18)` again; the `AnyLayout` and the two-column layout
are gone.

Not done:
- **Lower half not checked visually.** XCUITest can't scroll the inner display held in landscape, so
  reviews two-up, more like this and about still need a look in Device Hub.
- **Empty right side.** Coach and the synopsis leave the right third empty, as on Apple TV.

**Status: second take built, awaiting the owner's review.** It gates on geometry, not the hinge, so it
assumes D-2.

## D-10 · 2026-12-13 · Streaming service page runs under the side column, like the Movies tab

Owner: "check the tv provider screen and fix it".

What was wrong on the inner display in landscape:
- The hero stopped at the side column, unlike the Movies tab since D-8.
- The genre chips and the Top 10 row slid under the tab bar pill.

The fix is D-8's pattern:
- The page's scroll view ignores the horizontal safe area when there's a side column.
- The hero gets `sideColumn`.
- The filter controls and the grid pad themselves back out. The pinned filter bar's material still runs
  the full width.
- Top 10 clips at the column.

A DEBUG-only `-ProviderBrowseDemo` launch argument opens the first service's page, the way
`-MovieNightDemo` opens Movie Night. XCUITest can't scroll the feed down to it on the inner display in
landscape.

**Status: built, awaiting the owner's review** (screenshot sent 2026-12-13).

## D-11 · 2026-12-13 · Movie Night on the inner display: forms at a measure, posters at 2:3

Owner: "movie night looks shit also". All three screens had stretched to 867 pt.

- **Setup:**
  - The form keeps to 560 pt and the button to 440 pt, both centred.
  - The form's margins are whole points. Centred on a half point, the chips snapped a fraction narrower
    than their text and truncated it ("Sca…").
- **Swipe:** the deck keeps a poster's 2:3, sized from its measured height, and the progress bar matches
  its width. It used to crop the poster into a strip as wide as the screen.
- **Match:** at regular width, the winning card sits at 2:3 (293 × 440) beside the header, the actions
  and "Everyone also liked", so "View details" is on screen at once. The phone keeps its one column.
  This is an `if` on the size class, which is acceptable here because the screen's state lives in the
  view model.
- **Hand-off:** already fine.

On iPhone every new frame is `maxWidth: .infinity`, or the original branch.

Not yet done: fold avoidance in book pose (Phase 3). The centred setup form and the deck still cross the
fold.

**Status: built, awaiting the owner's review** (screenshots sent 2026-12-13).
