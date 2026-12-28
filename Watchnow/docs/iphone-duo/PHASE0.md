# iPhone Duo, Phase 0: verify and build the safety net

Status: **in progress.** Started 2026-12-12 on branch `iphone-duo-v2`, cut from `watchlist-providers`
`b5f9ed6` per D-1. That branch is 2 commits ahead of `main` and `main` has nothing it lacks, so a rebase
onto `main` after the merge will be trivial. No app code has changed.

| # | Item (PLAN §6 Phase 0) | Status |
|---|---|---|
| 1 | Which SDK built 2.4 | **Done: Xcode 27.2** (owner, from App Store Connect). 2.4 is live in full Duo mode |
| 2 | Device Hub baseline of the current build, every pose | Measurements done (below). Per-screen screenshots come from the harness tour, run once per pose |
| 3 | Questions Apple doesn't answer | Inner-portrait inset answered. The UI questions need the harness tour per pose |
| 4 | Regression harness for existing iPhones | Ported and running. The baseline of the unchanged app is being captured on SE, 17 Pro and 17 Pro Max (iOS 27.2) into `baseline/harness/`. The iOS 26.5 runtime is installed, but there are no 26.5 simulators yet |
| 5 | `ArrangementView` spike | Works. Flat landscape: `.split` halves the safe area (433.5 + 433.5), not at the crease; `.split.axes(.vertical)` drops the secondary pane entirely. Book and tabletop readings come in the next pose session |

---

## 1. Which SDK built 2.4

**Xcode 27.2**, per the owner from App Store Connect build metadata on 2026-12-12. The 27.2 SDK puts the
app in full Duo mode: edge to edge, with vertical bars. So the App Store build already shows Duo owners the
stretched iPhone layout seen in the [baseline screenshot](baseline/inner-landscape-movies-feed.jpg), with
the hero's Trailer button on the fold in book pose. This makes the D-4 "Duo-safe" step a fix for a live
problem, not a precaution.

## 2. Measured poses

These come from `WatchnowTests/DuoProbeTests.swift` running in watch mode inside the host app on the
"iPhone Duo" simulator (iOS 27.2), while the owner stepped through Device Hub. The raw readings are in
[baseline/poses/poses.jsonl](baseline/poses/poses.jsonl), 16 lines.

| Pose | Window (pt) | Size class | Safe area T/L/B/R | Fold (`.division`, active) | Status/camera (`.occlusion`) |
|---|---|---|---|---|---|
| Closed | 466 × 678 | compact / regular | 0 / 0 / 34 / **84** | none | camera (400, 29, 37×37) active; status column (382, 0, 84×174) active |
| Opening, hinge at 94° | 466 × 678 | compact / regular | same | none | same. **Still on the outer display** |
| Open flat, landscape | 951 × 669 | regular / regular | 0 / 0 / 34 / **84** | inactive (455.5, 0, 40×669) | status column (867, 0, 84×124); inner camera (677, 21, 58×37) inactive |
| Book, landscape, hinge at 134° | 951 × 669 | regular / regular | 0 / 0 / 34 / 84 | **(455.5, 0, 40×669)**, margins L/R 20 | same |
| Open flat, portrait | 669 × 951 | regular / regular | **82** / 0 / 34 / 0 | inactive (0, 455.5, 669×40) | status band (525, 0, 144×82); inner camera (611, 677, 37×58) inactive |
| Tabletop, portrait, hinge at 129–134° | 669 × 951 | regular / regular | 82 / 0 / 34 / 0 | **(0, 455.5, 669×40)**, margins T/B 20 | same |
| Nearly flat, hinge at 175° | either inner size | regular / regular | as flat | **none** | as flat |

### What this settles

- **The fold is 40 pt, with 20 pt of margin on each side.** In book pose it spans x 455.5–495.5; in
  tabletop it spans y 455.5–495.5. That means 80 pt to keep tappables out of: x 435.5–515.5 or
  y 435.5–515.5.
- **Hinge status and the fold region disagree near flat.** At 175° the hinge says `partiallyOpen` but
  there is no active division region. Layout keyed on the hinge would split the screen around a crease the
  system doesn't consider a fold. This is measured support for D-2 (gate on `.division`, not the hinge).
- **The app stays on the outer display while the phone is opening.** At 94° it is still 466 × 678. The
  switch to the inner display happens somewhere between 94° and 129°. State has to survive that resize,
  and nothing should be keyed to "the hinge started moving".
- **Inner portrait has normal bars and an 82 pt top inset.** This confirms the forum report. The side
  inset is 0 and the status band sits top-right (525, 0, 144×82).
- **Inner landscape keeps the side column.** It is 84 pt on the right, like the outer display, but only
  124 pt tall instead of 174. The rest of the right edge is free for the tab bar.
- **The orientation name is unreliable.** Inner portrait reports `portraitUpsideDown`, and inner landscape
  reports both `landscapeLeft` and `landscapeRight`. The inner camera's region moves with it: (677, 21),
  (216, 611), (611, 677). This matches Apple's advice never to read the interface orientation. Use size
  and regions.
- **Bottom inset is 34 in every pose.**
- **The inner camera region is never active in our app.** It only activates while the camera is in use.
  The always-on obstacle is the status column or band.
- **Hinge angle is in radians** (π = flat), whatever the docs say.

### Still open

- **Outer display in landscape.** No landscape reading came through on the outer display. That fits the
  portrait lock being honoured there (the signature didn't change), but the harness screenshot will
  confirm it.
- **Split View.** Not captured, because no odd width appeared. Optional, but Phase 5 needs it.

## 3. Phase 1 design notes from the numbers

- `AdaptiveLayout.foldFrame` should be the division frame **expanded by its margins**. That is Apple's own
  clearance figure, so we don't invent one. `foldAxis` comes from the frame's shape (taller than wide =
  book).
- `isTabletop` = an active division region with a horizontal axis. `isFolded` = any active division
  region. Neither reads the hinge.
- "Side column" = a non-zero leading or trailing safe-area inset. This is true on the outer display and
  inner landscape, and false in inner portrait, which is exactly where Apple says bars go vertical.
- Two-column Details only when the width is at least ~900 (inner landscape). Inner portrait (669) stays
  one column, as the plan says.

## 4. Tooling notes

- Poses can only be set in Device Hub (`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`).
  `simctl` has no pose command and XCUIAutomation has no hinge API. Each pose session needs the owner at
  Device Hub. Keep sessions batched: probe, spike and harness tour in one pass.
- `simctl io <udid> screenshot` needs `--display=1` (outer, 1398×2034) or `--display=3` (inner,
  2007×2853) on the Duo.
- Run tests with `-parallel-testing-enabled NO`. Otherwise `xcodebuild test` runs on a clone that doesn't
  share the pose.
- The probe runner (`probe-poses.py`) moves into `WatchnowUITests/harness/` once the harness port lands.

### The harness on iPhone Duo (found 2026-12-12)

- **Screenshots.** `XCUIScreen.main` is the *outer* display, black while the phone is open. Captures
  now use the screen whose size matches the app's window (`Harness.appScreen`). iPhones have one screen,
  so their captures are unchanged.
- **Taps and drags.** On the inner display held in landscape, XCUITest still treats the screen as
  portrait: the app frame reads 669 × 951 while the window is 951 × 669. The tour's own coordinate
  `tap(_:)` and drags land in the wrong place. XCUIElement's own `tap()` works.
  - The full tour can't run in that pose until its taps and drags account for this. That's a Phase 0
    follow-up.
- **`peek` flow.** Opt-in, run with `--flows launch,peek`. It opens the first watchlist title and
  captures its details, without scrolling. It's how the D-9 screenshots were taken, and it never runs in
  the normal tour.
- **Watchlist grid.** On the inner display in landscape it is 3 columns of very large posters. That is
  the Phase 3 even-columns item, and it shows clearly in the first peek capture.

### Harness noise (measured 2026-12-12, iPhone SE, iOS 27.2)

Two runs of the same unchanged build were diffed against each other. These differences appear on their
own, so `harness-diff` should learn to ignore them (follow-up):
- **Onboarding "loved" picks:** the same titles, in a different order.
- **Watchlist view-options menu:** ±1 pt horizontally (110 → 109 in one run, → 111 in another).
- **Long carousel strips on Details:** a `LazyHStack`'s content strip changes width (2871 → 2864 or
  2880, 2914 → 2864). SwiftUI estimates the cards it hasn't drawn yet. Every element's x, y and height
  stay the same.
- **Onboarding's last step:** the tab bar is sometimes captured mid-transition.
- **Live TMDB data:** the Movies feed, a service page and Search start drift with it. The diff already
  reports these as DRIFT.

Against that noise, the D-8/D-9 build on the SE showed nothing else: no difference that the same build
didn't also show against itself.
