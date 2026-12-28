# iPhone Duo support: plan v2

Status: **Draft, awaiting review. No code changed.**
Written: 2026-12-12 · Branch `watchlist-providers` at `b5f9ed6` · Toolchain Xcode 27.2 (27B52)

This replaces `docs/iphone-duo-plan.md` on the `iphone-duo` branch (v1, written 2026-10-26). Read v1 with
`git show iphone-duo:docs/iphone-duo-plan.md`. Its per-file analysis is still useful, but its line numbers,
several of its assumptions and its branch are out of date. Decisions that need the owner are in
[DECISIONS.md](DECISIONS.md) as D-1…D-7.

The hard constraint is unchanged: **existing iPhones must look and behave exactly as they do today.**

---

## 1. What changed since v1

### The code moved on

The `iphone-duo` branch sits on 2.3. Since then 2.4 shipped, the watchlist was rewritten and the home feed
got a new hero and four new rows. A trial merge (`git merge-tree`) of `iphone-duo` into `watchlist-providers`:

| File | Conflicted lines |
|---|---|
| `Screens/Watchlist/WatchlistView.swift` | 415 |
| `ViewComponents/Generic Views/MenuFeaturedView.swift` | 418 |
| `ContentView.swift` | 75 |
| `ViewComponents/Generic Views/ListSection.swift` | 68 |
| `Screens/ContentDetails/ContentDetailsView.swift` | 61 |
| `project.pbxproj` | 40 |
| `ViewComponents/MainListView/ContentMainView.swift` | 38 |
| `Screens/Watchlist/WatchlistGridView.swift` | 11 |
| `ViewComponents/Generic Views/ShimmerView.swift` | 7 |

Even with the text resolved, it would not compile:

- Watchlist list mode is gone (`WatchlistModel.Layout` is now `grid` / `browse`). v1's Watchlist split was
  built on `splitsWhenWide: layout == .list`, so the idea needs a new home, not just a fix.
- `FolderAlbumRow.swift` was deleted. The Duo side of the conflict still calls it.
- New pushes bypass v1's `Route` enum, which only knows `.details`: `ContentMainView.swift:209`
  (card selection), `:215` (provider browse), `MenuFeaturedView.swift:200`, `ProviderBrowseView.swift:145`.

New screens that v1 never saw:
- `Screens/ProviderBrowse/` (`ProviderBrowseView` is 1,221 lines)
- `WatchlistBrowseView`, `WatchlistFilter`, `WatchlistMenus` (title menu + options menu) and `WatchlistProviderFilterBar`
- `StillsArt`, `TitleLogoStore`
- the rewritten home hero and rows (`MenuFeaturedView`, `TopCard`, `BottomCard`)

The branch's last commit ("iphone duo wip") also carries things that should not reach `main`:
- the `watchnow-header` tool with 31 MB of `.mov` files
- a committed `UserInterfaceState.xcuserstate`
- a UI-test harness whose driver scripts (`harness-run.sh`, `harness-diff`) were never committed

### Apple published the rules

Since v1, Apple published a Human Interface Guidelines page (9 Sep), a technology overview, six Tech Talks
and a DTS-written Group Lab summary (sources in §9). They overturn four of v1's assumptions:

1. **The inner display ignores supported orientations.** Apple says it "doesn't honor your supported
   interface orientations". Confirmed here: our portrait-only build runs in landscape on the inner display
   (§2). v1 Phase 5's "unlock landscape on hinge devices" is obsolete. Portrait **and** landscape on the
   inner display are mandatory, not optional.
2. **There is no inner-vs-outer API, and the hinge must not drive layout.** "There is intentionally no API"
   to tell the displays apart, and `onHingeChange` is "for input and effects, never for layout". v1 ANDed
   `hasHinge` into every gate as a kill switch. That contradicts the guidance and is redundant anyway (see §4).
   → **D-2**.
3. **The SDK decides the mode, not an opt-in.**
   - iOS 26 SDK or older: the app is shown at iPhone size, centred.
   - iOS 27.0 SDK: it fills most of the screen.
   - iOS 27.1 SDK: edge to edge, with toolbars and tab bars moved to a vertical column.

   We build with Xcode 27.2, so **every build we ship from now on is in full Duo mode, ready or not.**
   **2.4 was built with Xcode 27.2** (confirmed in Phase 0), so it is already live like that. → **D-4**.
4. **Toolbar rules are concrete now.**
   - Order: Back/Close first (`.cancellationAction`), then the prominent action (`.topBarPinnedTrailing`).
   - Every item needs an icon and a title. Title-only items stay horizontal unless `axisBehavior` says otherwise.
   - Opt out per screen with `toolbarVerticalBehavior(.disabled)`.
   - Choose where a sheet sits with `presentationPlacement(_:)`.
   - Only bars owned by navigation containers go vertical. Standalone bars are ignored.

Also new:
- Duo screenshots in App Store Connect are optional today and earn a "made for iPhone Duo" badge.
  They become required from April 2027. Whether that covers every app or only 27.1-SDK builds is disputed
  on the forums. → **D-6**.
- Folding is a resize, not a relaunch. The process, scroll position, text input and keyboard survive on
  their own.

---

## 2. What we know (measured or from Apple)

| | Outer (closed) | Inner, landscape (held like a book) | Inner, portrait (rotated) |
|---|---|---|---|
| Points @3x | 466 × 678 | 951 × 669 | 669 × 951 |
| Screenshot px | 1398 × 2034 | 2853 × 2007 | 2007 × 2853 |
| Size class (w/h) | compact / regular | regular / regular | regular / regular |
| Bars | side column, right edge | side column, right edge | normal top / bottom |
| Safe area T/L/B/R | 0 / 0 / 34 / 84 | 0 / 0 / 34 / 84 | 82 / 0 / 34 / 0 |
| Fold when partly open | n/a | vertical, x 455.5–495.5, + 20 pt margins ("book") | horizontal, y 455.5–495.5, + 20 pt margins ("tabletop") |
| Our orientation lock | honoured (portrait) | **ignored** | **ignored** |

The safe areas and folds were measured on the simulator in every pose on 2026-12-12 (Phase 0). They are
in [PHASE0.md §2](PHASE0.md), along with what they settle.

**The current build on the inner display.** Measured 2026-12-12 on the "iPhone Duo" simulator; the
screenshot is [baseline/inner-landscape-movies-feed.jpg](baseline/inner-landscape-movies-feed.jpg):
- Full canvas, not letterboxed. The status bar and tab bar sit in a right-hand column, and the hero art
  bleeds under it.
- The layout is the iPhone one stretched to 866 pt. The Movie Night banner and the genre chips run the full
  width. The hero copy is centred in the content area (x ≈ 433), so the **Trailer button straddles the fold**
  (x ≈ 475). That is fine when the phone is flat, but it is a tappable control on the crease in book pose.
- The Apple TV app is not on the simulator, and simulator taps still map to the 466 × 678 outer space while
  the device is unfolded. The rest of the baseline needs Device Hub (Phase 0).

**APIs.** These are all iOS 27.x. The app targets iOS 18, so each use goes behind `#available`.

| Need | SwiftUI | iOS |
|---|---|---|
| Fold and camera geometry | `GeometryProxy.reservedRegions(kind: .division / .occlusion)` | 27.1 |
| Hinge (effects only) | `onHingeChange`, `DeviceHinge` | 27.1 |
| Two panes in one screen | `ArrangementView` + `.arrangementViewStyle(.split / .overlay)` | 27.1 |
| Toolbar overflow order | `.visibilityPriority(.high / .low)`, `ToolbarOverflowMenu` | 27.0 |
| Compression when crowded | `.toolbarVerticalCompressionBehavior(...)` | 27.1 |
| Opt a screen out of side bars | `.toolbarVerticalBehavior(.disabled)`, read `toolbarVerticalEdge` | 27.1 |
| Sheet side | `.presentationPlacement(_:)` | 27.1 |
| Tab bar as sidebar | `.tabViewStyle(.sidebarAdaptable)` (18), `.defaultTabBarPlacement(.sidebar)` (27.1) | 18 / 27.1 |

---

## 3. What Apple's own apps do, and what we take from them

**Apple TV app: what is actually known.** Very little about its inner-display layout. Apple only says it
"uses the larger canvas for movies and series", and one outlet notes it was never demonstrated at the launch
event. No source describes its sidebar, Up Next or detail-page layout on Duo. The simulator does not include
it. If a real Duo is ever at hand (an Apple Store demo unit is enough), ten minutes with the TV app would be
worth more than any of this.

What is known is consistent across Apple and reviewers:

| Pattern | Who does it | Where it goes in Watchnow |
|---|---|---|
| **Tabletop:** video on the top half, controls on the stable bottom half | Apple TV (Tom's Guide, TapSmart), Podcasts, Prime Video (Apple newsroom) | Details hero trailer: player above the fold, title, actions and Coach below (Phase 3) |
| **Full-width hero background**, every tappable inset from the side column | Apple's own Duo design talk | Home hero and Details hero (Phase 2) |
| **Two-column layout** inside one screen | Music (Apple's example) | Details: "decide" column and "explore" column (Phase 3) |
| **Split list + detail**, one extra level on the inner display only | Mail, Notes, Reminders | Watchlist and Search results (Phase 4) |
| **Tab bar as sidebar** | Health; the iPad TV app (Home, Apple TV, Store, Library) | Optional. Apple says it "isn't for every app" → **D-3** |
| **iPad layouts reused as-is** | Podcasts ("this split layout from iPad lends itself pretty well") | Anything we'd do for iPad regular width applies |
| **Even grid columns**, 50/50 splits in book pose | System guidance | Every poster grid (Phase 3) |

**Video carries over between displays only for AVKit.** Our trailers are YouTube iframes in a `WKWebView`
([HeroTrailerView.swift](../../ViewComponents/DetailsView/HeroTrailerView.swift),
[VideoView.swift](../../ViewComponents/DetailsView/VideoView.swift)). Picture-in-picture and keeping
playback across fold and unfold are therefore ours to keep working. Playback survives only if the web view
is never rebuilt, which is one more reason for the "same view tree" rule in §4.

---

## 4. Guarantees and rules

**Existing iPhones are untouched because of what we gate on, not because of the hinge.** Every Duo change
reads only these:
- `horizontalSizeClass == .regular`, which means the inner display
- a non-zero leading or trailing safe-area inset, which means a side column
- an active `.division` reserved region, which means partly folded
- `.occlusion` regions, for the camera

The app is portrait-only on iPhone, so none of these can be true on any current iPhone. That includes the
Pro Max: it reports regular width only in landscape, which we don't allow. On iOS < 27.1 the reserved
regions are simply absent.

v1's `hasHinge` kill switch is dropped. Apple says not to use the hinge for layout, and it adds nothing to
the gates above (D-2). The regression harness (Phase 0) is the proof instead.

**Change classes** (kept from v1):
- **[D]** runs only behind the gates above.
- **[N]** a neutral refactor that produces identical output on iPhone, proven by the harness.
- **[B]** a bug that also affects iPhone. These are listed separately in §8, each the owner's call.

**Same view tree across fold and unfold.** Never write `if wide { A } else { B }` around stateful views.
Use `AnyLayout`, modifiers and derived parameters. Otherwise unfolding resets scroll position, the playing
trailer, pushed screens, open sheets and Coach answers. Swap containers only where the state they would
lose has been hoisted first (Phase 4).

**Design for two size classes, not six poses.** That is Apple's own framing. The only per-pose work is fold
avoidance (book) and the tabletop trailer, and both read the `.division` region, never the hinge.

---

## 5. Strategy: a fresh branch, porting from `iphone-duo`

Rebasing 3 commits that conflict in 9 files, onto screens that were redesigned, costs more than redoing the
redesigned screens. → **D-1**.

Recommended:
1. Start a fresh branch from `main` once `watchlist-providers` has merged.
2. Port, file by file, what still applies.
3. Rewrite only the screens that changed.
4. Keep `iphone-duo` as a read-only reference until Duo support ships, then delete it.

| Bucket | What |
|---|---|
| **Port almost as-is** | `Helpers/AdaptiveLayout.swift` (remove the `hasHinge` gating; add inner-portrait handling), `CardZoom` replacing the 3 `UIScreen.main` reads, `BannerAdView` resize coordinator + measured `InlineBannerSection`, toolbar `Label`s in Details / ContentView / Movie Night, measured "Read more" in `DetailsView`, hoisted Person sheet, Seasons / Person as inspectors, `SearchStartView` two columns, `SearchHeroMarquee` measured slots, Movie Night splits, Onboarding / What's New / Settings fixes, `RoutingTests.swift` |
| **Redo on the new code** | `MenuFeaturedView` (new hero), `ContentMainView` / `ListSection` / new rows, `WatchlistView` + `WatchlistGridView` + `WatchlistBrowseView` + filter bar + menus, `Helpers/Routing.swift` (`Route` needs provider browse and card selection), `ShimmerView` skeletons |
| **New** | `ProviderBrowseView` and its model, tabletop trailer, `presentationPlacement` on sheets, toolbar order (Close first, pinned trailing) |
| **Leave out** | `watchnow-header` and its `.mov`s (own repo or branch if wanted), the committed `xcuserstate`, and the UI harness until its scripts exist |

---

## 6. Phases

Effort: S < 1 day, M 1–3 days, L 3+ days.

### Phase 0: Verify and build the safety net (no app changes) · M

1. ~~**Verify which SDK built 2.4.**~~ Done: Xcode 27.2. Duo owners see the stretched layout today, so the
   Duo-safe release (§7) is urgent.
2. **Device Hub baseline of the current build** in every pose, saved under `baseline/`:
   - outer portrait
   - inner landscape (flat and book)
   - inner portrait (flat and tabletop)
   - Split View
   - every screen in the Phase 6 list
3. **Answer what Apple doesn't document**, each in a few minutes on the simulator:
   - How `toolbarTitleMenu` (Watchlist folders) renders in a vertical bar.
   - How the `.principal` item in `ProviderBrowseView.swift:137` renders there.
   - Whether the hero `WKWebView` keeps playing through fold and unfold.
   - The inner-portrait top inset (reported as 82 pt).
   - Split View widths.
   - Whether our `.medium` / `.fraction(0.7)` sheets get vertical bars on the outer display.
4. **Regression harness for existing iPhones.**
   - Port `WatchnowUITests` from `iphone-duo` and write and commit its driver scripts this time.
   - It renders each key screen with fixture data and records a layout fingerprint: the frame and label
     of every accessibility element, plus a PNG to eyeball.
   - Devices: iPhone SE (3rd gen), 17 Pro and 17 Pro Max, on iOS 26.5 and 27.2.
   - Capture the baseline before any app change. Every later phase must match it exactly.
5. **Spike `ArrangementView`** for Movie Night. Apple says never to put it inside a List or ScrollView.

### Phase 1: Foundation · M

- **`AdaptiveLayout` environment value.** [D]
  - Fields: size, the four safe-area insets, size classes, `foldFrame` + `foldAxis` (vertical = book,
    horizontal = tabletop), `occlusions`.
  - Flags: `isRegular`, `hasSideBars`, `isFolded`, `isTabletop`, `isShort`.
  - Helpers: `evenColumns(minCellWidth:)`, `readableWidth`, `half(_:)`.
  - Measured with `onGeometryChange` + `reservedRegions`, at `ContentView` and the root of every sheet and
    cover. On iOS < 27.1 and on every current iPhone, all flags are false.
- **Replace `UIScreen.main`** in the card zoom with scroll-relative geometry. [N]
  - Sites: `ScrollableContentView.swift:72`, `StreamingServicesSection.swift:192`, `Helpers/Scale.swift:22`.
  - Delete `Scale.swift` and the dead iOS < 18 branches.
- **Restoring caption** `ContentView.swift:172` (`.padding(.bottom, 90)`): use a `safeAreaInset` when there
  are side bars or regular width. [D]
- **State robustness.** Invisible on iPhone, required for fold and unfold. [N]
  - Move the reminder `.task` / `.onChange` out of the toolbar (`ContentDetailsView.swift:544-553`).
  - Hoist the per-row sheets (`GenericListView.swift:207`, the Cast Person sheet).
  - Guard refetch-on-appear (`ContentMainView.swift:246`, the Details `.task`).
  - Add `.scrollPosition` to Details.
  - Make sure neither trailer web view is rebuilt on a size change.

### Phase 2: Outer display (compact, short, side column) · L

What Duo owners see most. Every task is [D].

- **Ads first; this is a policy risk.**
  - Create the banner only once its width is measured, and subtract the side insets
    (`InlineBannerSection.swift:35-41`).
  - Resize on width change, debounced (`BannerAdView.swift:84`).
  - Check that interstitial close buttons clear the camera corner. Apple suppresses touches over the camera.
- **Home hero (new `MenuFeaturedView`).**
  - The art bleeds full width under the side column; copy, dots and buttons stay in the inset area
    (Apple's hero pattern).
  - The scrim follows `safeAreaInsets.top` (0 here) plus a side scrim behind the status column: `fadeHeight` at
    `:76`, `scrims()` at `:406-427`.
- **Details.**
  - Pass all four insets (`ContentDetailsView.swift:87`), and give the hero a minimum top padding because top = 0.
  - Cap the trailer height to the available height.
  - Match the skeleton hero to the real one (`ShimmerView.swift:110`).
  - Sheet detents fall back to `.large` when 70% of the height is under ~420 pt. An SE is unaffected.
- **Toolbars app-wide, in Apple's order.**
  - Close/Back first (`.cancellationAction`), then the main action (`.topBarPinnedTrailing`). Every item
    gets `Label(title, systemImage:)`.
  - Details: split the bell + share `HStack` into a `ToolbarItemGroup` and give the bell `.visibilityPriority(.high)`.
  - Settings gear and debug hammer: one group, settings low priority.
  - Watchlist: verify the title menu in a vertical bar (Phase 0), and add a `Label` to the options menu.
  - Movie Night close, Reviews filter, VideoView close.
  - "Done" text buttons get a symbol only when there are side bars, so iOS 26 iPhones don't change.
  - Single-control sheets may opt out with `toolbarVerticalBehavior(.disabled)`.
  - The soft scroll edge gets `.trailing` when there are side bars (`ViewModifiers.swift:35`).
- **Watchlist (new).** Check that the provider filter bar and folder chips stay clear of the side column;
  move the confirmation dialog anchor and the toast clear of the camera corner.
- **Provider browse (new).** It is mostly fine because its decorative glow ignores safe areas on purpose.
  Check the principal item (Phase 0) and that the grid sits inside the inset area.
- **Short height (678 pt)**, all carried from v1 with new refs to be confirmed:
  - Movie Night match hero `min(440, 50%)` and swipe card 2:3 fit
  - Search start hero `238 + topInset`
  - Onboarding welcome `min(560, viewport)`
  - What's New header scrolls when short

### Phase 3: Inner display (regular width, both orientations, both partial poses) · L

Every task is [D]. The rule: nothing stretched, and nothing tappable or readable on the fold in book pose.

- **Fold avoidance.** `.avoidsFold()` moves centred content into one half using the `.division` frame:
  empty states, HUDs, Movie Night overlays, the Search hint, page dots and pause, and the **home hero copy
  and Trailer button** (seen on the fold in §2). Scrolling lists stay put, as Apple says.
- **Tabletop (horizontal fold), the Apple TV pattern.** On Details, the hero/trailer occupies the top half
  above `foldFrame.minY`, and title, actions, Coach and providers scroll in the bottom half. Movie Night
  swipe follows the same rule: card on top, Pass/Keep below.
- **Even columns everywhere.**
  - Watchlist grid (`WatchlistGridView.swift:61`, fixed 3) and Provider browse grid
    (`ProviderBrowseView.swift:53`, adaptive 104–170, which can land on 7) → `evenColumns`.
  - Onboarding picks → 6.
  - Cast "See all" and Seasons episodes → even counts.
- **Home feed.**
  - Hero: 2 cards per page, or a 16:9-capped backdrop, with dots leading.
  - Rows: 2-up pages.
  - Movie Night banner at a readable width.
  - `FlowLayout` breaks per half.
  - Marquee and poster wall sized from the measured size.
- **Details, two columns (the Music pattern).**
  - `AnyLayout(HStack)` when regular width; same children, same order.
  - Leading column "decide": hero, actions, Coach, providers, synopsis.
  - Trailing column "explore": seasons, cast, reviews, more like this, about.
  - Split at the fold when one exists, otherwise at the middle.
  - Inner portrait (669 wide) stays one column with a capped hero. Two columns at 334 pt each are too narrow.
- **Sheets.**
  - Seasons and Person become `.inspector` when regular width. Inspectors stay horizontal (Apple).
  - Cast "See all", All reviews and What's New use `.presentationSizing(.page)`.
  - Sheets get explicit `presentationPlacement` where centred-on-fold is wrong.
  - Close buttons are added where the regular-width form sheet has none.
- **Watchlist, Search, Movie Night, Onboarding, Settings, ads:** the v1 Phase 3 items carry over, minus list
  mode. Provider filter bar and folder chips go to a readable width. Banners lead-align in one half.

### Phase 4: The extra level on the inner display (list + detail) · L

Apple frames this as "if it makes sense". For Watchlist and Search results it does.

1. **Value-based routing.** [N]
   - Port `Routing.swift` and extend `Route` with `.providerBrowse` and the card-selection push.
   - Convert every closure-style `NavigationLink` and view-local `navigationDestination`, now about 12 sites
     including the 4 new ones in §1.
   - Keep the zoom transitions.
   - This is the only refactor on the shared iPhone path, so it needs the harness plus manual zoom checks.
2. **Watchlist.**
   - Regular width: a `NavigationSplitView`. The content column is the grid (2 even columns) or Browse; the
     detail column is `ContentDetailsView`, which is narrow there and so uses its one-column layout.
   - Folders stay in the title menu.
   - Book pose gets the system 50/50 automatically.
   - Compact: exactly today's `NavigationStack`.
   - On unfold, `path.first` becomes the selection; on fold it becomes `path[0]`. Nothing pops.
3. **Search results** get the same treatment.
4. **Feeds** stay a full-width stack. Details already gets two columns from Phase 3.
5. **Optional, depending on D-3:**
   - `.tabViewStyle(.sidebarAdaptable)` on the existing `TabView` (`ContentView.swift:87`, iOS 18 API), with
     Watchlist folders and the user's streaming services as sidebar sections. That is the iPad TV app's shape.
   - It needs the routing above, and should come after it.

### Phase 5: Multitasking and outer landscape · S

- **Split View:** every app takes part. Verify each split width, and that our bars sit on the app's outer edge.
- **Multiple windows** are possible on the inner display only. Out of scope: Watchnow is single-scene.
- **Outer landscape (tent pose):** Apple suggests it. Our portrait lock is honoured there, so this is a
  choice, not a fix. → **D-5**.
- The v1 orientation-unlock work is dropped: the inner display already ignores the lock.

### Phase 6: QA and release · M

- **Device Hub matrix:** every screen × {outer, inner landscape, inner portrait, book, tabletop, Split View},
  each also with:
  - largest accessibility text size
  - dark and light appearance
  - right-to-left (side bars stay on the hardware side)
  - fold and unfold mid-flow: trailer playing, sheet open, pushed details, Movie Night half-way, rename field focused
- **Screens:**
  - Movies, Series, Details (movie and series)
  - Search start and results
  - Watchlist grid and Browse, folders, provider filter
  - Provider browse
  - What's New, Settings
  - Movie Night (setup, swipe, match)
  - Onboarding
- **Harness:** must match the Phase 0 baseline exactly on SE, 17 Pro and 17 Pro Max.
- **Unit tests:** run the suite. The known flaky one is
  `WhatsNewRegressionTests.testUnpresentedBriefingRollsBackAndKeepsItsChanges`.
- **App Store:**
  - Duo screenshots: outer 1398 × 2034, inner 2007 × 2853, through the existing `fastlane deliver` set-up (D-6).
  - Release notes.

---

## 7. Release sequencing (D-4)

Because any 27.1+ SDK build is already edge to edge on Duo, "wait until Duo support is complete" is not a
neutral option. Every release in between ships the stretched layout. Recommended:

- **Step 1, "Duo-safe"** (Phases 0, 1, 2, plus the cheap inner-display fixes from Phase 3):
  - fold avoidance for the hero and empty states
  - readable-width caps on banners and buttons
  - even grid columns
  - ads at the right width
  - the tabletop trailer, if it is cheap after the Phase 0 spike

  This can ride with the next regular release.
- **Step 2, "Made for iPhone Duo":**
  - Details two columns
  - Watchlist and Search split views
  - optional sidebar (D-3)
  - Duo screenshots and the badge

  Ideally before the April 2027 screenshot requirement.

---

## 8. Found along the way: affects current iPhones too (owner's call, not needed for Duo)

v1 §5 still applies. Re-checked on the current code:

- `VideoView.swift:19` calls `load()` on every `updateUIView`. Any SwiftUI update can restart the trailer or
  reload the web sheet.
- Some sheets (Cast, Person, Reviews, About, JustWatch) don't set `coversDetailsPage`, so the hero trailer
  keeps playing under them.
- `UINavigationController+Extension.swift` overrides `viewDidLoad` in an extension and sets the swipe-back
  delegate to `nil` app-wide.
- `BannerAdView.swift:69` uses the deprecated `currentOrientationAnchoredAdaptiveBanner`.
- Dead code from v1's list: re-check before deleting, because 2.4 may have revived or removed some of it.

---

## 9. Sources

**Apple:**
- [HIG: Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)
- [Preparing your app for iPhone Duo](https://developer.apple.com/documentation/technologyoverviews/preparing-your-app-for-iphone-duo)
- [Prepare page](https://developer.apple.com/iphone-duo/prepare/)
- Tech Talks: [Prepare your app](https://developer.apple.com/videos/play/tech-talks/111461/),
  [Raise the bar](https://developer.apple.com/videos/play/tech-talks/111462/),
  [Strike a pose](https://developer.apple.com/videos/play/tech-talks/111463/),
  [Multiple displays and scenes](https://developer.apple.com/videos/play/tech-talks/111464/),
  [Design for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111466/)
- [DTS Group Lab summary](https://developer.apple.com/forums/thread/847644)
- [No inner/outer API](https://developer.apple.com/forums/thread/847995)
- [New APIs not required for review](https://developer.apple.com/forums/thread/847887)
- [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications)
- [Screenshot requirement news](https://developer.apple.com/news/?id=kkphp5qo)
- [ReservedRegion](https://developer.apple.com/documentation/swiftui/reservedregion),
  [ArrangementView](https://developer.apple.com/documentation/swiftui/arrangementview),
  [DeviceHinge](https://developer.apple.com/documentation/swiftui/devicehinge),
  [toolbarVerticalBehavior](https://developer.apple.com/documentation/swiftui/view/toolbarverticalbehavior(_:))
- Newsroom: [launch](https://www.apple.com/newsroom/2026/09/apple-unveils-iphone-duo/),
  [developers' Duo apps](https://apple.com/newsroom/2026/10/developers-bring-incredible-new-app-experiences-to-iphone-duo/),
  [specs](https://www.apple.com/iphone-duo/specs/)

**Apple TV app and reviews:**
- [MacStories roundup](https://macstories.net/roundups/iphone-duo-review-roundup-great-hinge-messy-apps-and-everybody-misses-face-id/)
  (Tom's Guide on TV-app tabletop)
- [TapSmart half-fold](https://www.tapsmart.com/tips-and-tricks/iphone-duo-half-fold/)
- [What's on Netflix](https://www.whats-on-netflix.com/news/netflix-has-redesigned-its-mobile-app-for-iphone-duo-whats-different/)
- [9to5Mac review](https://www.9to5mac.com/2026/10/21/iphone-duo-review/)
- [MacRumors review](https://macrumors.com/review/iphone-duo/)
- [Macworld review](https://macworld.com/article/3272761/iphone-duo-review.html)
- [Apple TV app redesign, 2023](https://www.apple.com/newsroom/2023/12/redesigned-apple-tv-app-elevates-the-viewing-experience/)

**Third-party technical:**
- [Classmethod: reserved regions](https://dev.classmethod.jp/en/articles/ios27-1-iphone-duo-reserved-regions/)
- [Blake Crosley](https://blakecrosley.com/blog/iphone-duo-for-developers)
- [Kodeco](https://www.kodeco.com/54224360-seeing-double-with-the-iphone-duo)
