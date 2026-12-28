# Regression harness

Proves that a change leaves today's iPhones laid out exactly as before. A UI
test (`WatchnowUITests/RegressionTourUITests.swift`) walks the app's key
screens and, for each, records a **fingerprint** — the type, label, value and
frame of every accessibility element — plus a screenshot. `harness-diff`
compares two such captures screen by screen.

## Run

```sh
# Capture: build once, then each simulator in turn (≈12 min per device).
WatchnowUITests/harness/harness-run.sh --erase /tmp/harness/candidate <udid> [<udid>…]

# Compare with the committed baseline (or with another capture).
WatchnowUITests/harness/harness-diff Watchnow/docs/iphone-duo/baseline/harness /tmp/harness/candidate
```

`harness-run.sh` options: `--erase`, `--flows movies,search` (subset of the
seeded tour), `--phases onboarding,tour`, `--derived-data DIR`,
`--skip-build`, `--keep-status-bar`. It sets `DEVELOPER_DIR` to Xcode.app
itself when `xcode-select` points at the Command Line Tools.

`--erase` erases each simulator before its run, and only simulators with
"harness" in their name (others are skipped with a note). Use it: Watchnow
mirrors its watchlist and onboarding flag into the iCloud key-value store,
which on a simulator lives outside the app, survives `simctl uninstall` and
hands both back to the next install — so without an erase, onboarding never
shows again after the first run (that flow then fails with a message saying
so; the rest of the tour is unaffected).

Simulators used for the baseline (iOS 27.2): `iPhone SE (harness)`,
`iPhone 17 Pro (harness)`, `iPhone 17 Pro Max (harness)`. Any simulator of the
same model and runtime gives comparable captures: output goes to
`<out>/<model>-ios<runtime>/`, e.g. `iphone-17-pro-ios27.2/`.

To run the tour from Xcode or a plain `xcodebuild test`, set `HARNESS_RUN=1`
(captures become test attachments) or `HARNESS_OUT=<dir>` in the test
environment. Without either, both tests skip, so the scheme's normal test run
and `xcodebuild test -only-testing:WatchnowTests` are unaffected.

## What a run does

Per device:

1. **onboarding** phase: uninstall, fresh install, `testOnboardingTour`
   (welcome, the three steps skipped, finish, notification explainer
   answered "Not now", empty watchlist).
2. **tour** phase: uninstall, install, write `fixtures/watchlist.plist`
   (19 titles, folders "Family" and "Date Night", where each title streams)
   into the app's own preferences file, with "last synced" and "last opened"
   set to now so no sync rewrites it and no away-briefing pops up; then
   `testRegressionTour`: Movies feed (top, scrolled), a streaming service's
   page, Movie Night (setup, swipe, hand-off, match), Series feed, Search
   (start, results for "dune"), Watchlist (grid, view options menu, folder
   menu, a folder, a service filter, Browse), Details of a movie and a series
   from the watchlist (top, scrolled, cast sheet, seasons sheet), Settings,
   and What's New (through the DEBUG test bench, which needs a relaunch
   without `-screenshotMode`).

The status bar is pinned to 9:41, appearance to light, text size to the
default; the app runs with `-AppleLanguages (en) -AppleLocale en_US`. System
and consent prompts always get the most private answer ("Don't Allow", "Ask
App Not to Track", "Do not consent" / reject all).

Output per device: `<screen>.txt`, `png/<screen>.png`, `png/<screen>.anim.png`
(pixels that moved while capturing), `_run-log.txt`, `_device.txt`,
`_volatile.txt`, and `_failed-<flow>.txt` / `_unstable-<screen>.txt` when
something went wrong. xcodebuild logs and result bundles: `<out>/_build/`.

## Reading harness-diff

| Verdict | Meaning |
|---|---|
| `MATCH` | Same elements, same frames. `-scrolled` screens may be off by `--scroll-tolerance` (3 pt) vertically, and rows grazing the window edge may come and go: a synthesized drag lands a point or two differently. Screens in `_volatile.txt` (Movie Night swipe and match: the deck is shuffled) ignore labels and text and compare the frame of every other element, aligned by tree shape. Unlabelled empty containers are ignored everywhere. |
| `LAYOUT` | Same elements in different places or nesting, or the bars moved. **This is a regression** unless the change was meant to move things. |
| `DRIFT` | The content changed — live TMDB data (feeds, search, provider pages, recommendations on Details). Layout can't be judged on that screen. |
| `MISSING` | Captured on one side only: a flow failed (see `_run-log.txt`) or a screen was added. |

Exit status: `0` all match, `1` layout changes or missing screens, `2` only
drift, `64` usage error. `-v` prints the differing lines; `--pixels` also
diffs the screenshots outside the animation masks and writes
`<candidate>/<device>/_diff/<screen>.png` (informational).

Data drift is the harness's real limit: the feeds change daily. To prove a
change neutral, capture **both builds back to back**, e.g. check out the base
commit, run `harness-run.sh /tmp/h/base …`, check out the change, run
`harness-run.sh /tmp/h/change …`, then `harness-diff /tmp/h/base /tmp/h/change`.
The watchlist screens and both Details pages use fixture titles and only drift
when TMDB edits those titles.

## Updating the baseline

```sh
WatchnowUITests/harness/harness-run.sh /tmp/h/new <se-udid> <17pro-udid> <17promax-udid>
rsync -a --delete --exclude _build /tmp/h/new/ Watchnow/docs/iphone-duo/baseline/harness/
```

Keep `Watchnow/docs/iphone-duo/baseline/harness/.gitignore` (it keeps `png/`
out of git).
