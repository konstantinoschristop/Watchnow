#!/bin/bash
#
# harness-run.sh — capture the regression tour on one or more simulators.
#
#   harness-run.sh [options] <out-dir> <device-udid>...
#
# Builds the app and WatchnowUITests once (build-for-testing), then on each
# device, one after the other:
#
#   phase "onboarding"  uninstall Watchnow, run testOnboardingTour on the
#                       fresh install (onboarding skipped step by step)
#   phase "tour"        uninstall, install, seed the fixture watchlist
#                       (fixtures/watchlist.plist) straight into the app's
#                       preferences, run testRegressionTour
#
# and writes <out-dir>/<device-slug>/ — e.g. iphone-17-pro-ios27.2/:
#
#   <screen>.txt         accessibility fingerprint (what harness-diff reads)
#   png/<screen>.png     screenshot to eyeball
#   png/<screen>.anim.png  pixels that moved during the capture (animation
#                        mask, used by `harness-diff --pixels`)
#   _run-log.txt         the tour's log: every capture, SKIP and FAILED flow
#   _device.txt          device, runtime, build and time of the run
#   _volatile.txt        screens whose content is random by design
#   _failed-*.txt, _unstable-*.txt  diagnostics, when something went wrong
#
# xcodebuild logs and result bundles go to <out-dir>/_build/.
#
# The device slug is the device *model* and runtime, not the simulator's
# name, so captures from two simulators of the same model compare.
#
# Options:
#   --flows LIST         only these flows of the seeded tour, comma-separated
#                        (movies, provider-browse, movie-night, series,
#                        search, watchlist, details, settings, whats-new)
#   --phases LIST        onboarding,tour (default: both)
#   --derived-data DIR   build location (default: $HARNESS_DERIVED_DATA, or
#                        ~/Library/Developer/Xcode/DerivedData/WatchnowHarness)
#   --skip-build         reuse the last build-for-testing in --derived-data
#   --erase              erase each simulator first (only those with
#                        "harness" in their name; others are left alone).
#                        Needed for the onboarding phase on a simulator that
#                        has run Watchnow before: the app mirrors its
#                        watchlist and onboarding flag into the iCloud
#                        key-value store, which survives uninstall and hands
#                        them back to the next install.
#   --keep-status-bar    don't override the status bar (default: 9:41, full
#                        battery, full bars, so screenshots compare)
#
# Exit status: 0 when every phase ran and no flow FAILED; 1 otherwise (the
# other devices are still run); 64 on a usage error.
#
# Needs Xcode: when xcode-select points at the Command Line Tools,
# DEVELOPER_DIR defaults to /Applications/Xcode.app/Contents/Developer.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
BUNDLE_ID="k.christopoulos.Watchnow"
FIXTURE="$HERE/fixtures/watchlist.plist"

usage() {
    sed -n '3,/^$/p' "$0" | sed -n '/^#/p' | sed 's/^# \{0,1\}//'
    exit 64
}

FLOWS=""
PHASES="onboarding,tour"
DERIVED="${HARNESS_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/WatchnowHarness}"
SKIP_BUILD=0
KEEP_STATUS_BAR=0
ERASE=0
POSITIONAL=()
while [ $# -gt 0 ]; do
    case "$1" in
        --flows) FLOWS="${2:?}"; shift 2 ;;
        --phases) PHASES="${2:?}"; shift 2 ;;
        --derived-data) DERIVED="${2:?}"; shift 2 ;;
        --skip-build) SKIP_BUILD=1; shift ;;
        --erase) ERASE=1; shift ;;
        --keep-status-bar) KEEP_STATUS_BAR=1; shift ;;
        -h|--help) usage ;;
        -*) echo "harness-run: unknown option $1" >&2; usage ;;
        *) POSITIONAL+=("$1"); shift ;;
    esac
done
[ ${#POSITIONAL[@]} -ge 2 ] || usage
OUT="${POSITIONAL[0]}"
DEVICES=("${POSITIONAL[@]:1}")

if [ -z "${DEVELOPER_DIR:-}" ] && [[ "$(xcode-select -p 2>/dev/null)" == *CommandLineTools* ]] \
    && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

mkdir -p "$OUT/_build"
OUT="$(cd "$OUT" && pwd)"
DERIVED_ABS="$(mkdir -p "$DERIVED" && cd "$DERIVED" && pwd)"

log() { printf '[harness-run %s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# ── The pixel tool (compiled once per source version) ───────────────────
image_tool() {
    local cache="${HARNESS_TOOLS:-$HOME/Library/Caches/watchnow-harness}"
    local digest
    digest="$(shasum "$HERE/HarnessImage.swift" | cut -c1-12)"
    local bin="$cache/harness-image-$digest"
    if [ ! -x "$bin" ]; then
        mkdir -p "$cache"
        xcrun swiftc -O -o "$bin" "$HERE/HarnessImage.swift" >&2 || return 1
    fi
    echo "$bin"
}

# ── Build once ──────────────────────────────────────────────────────────
if [ "$SKIP_BUILD" -eq 0 ]; then
    log "build-for-testing → $DERIVED_ABS (log: $OUT/_build/build.log)"
    if ! xcodebuild build-for-testing \
            -project "$REPO/Watchnow.xcodeproj" -scheme Watchnow \
            -destination 'generic/platform=iOS Simulator' \
            -derivedDataPath "$DERIVED_ABS" >"$OUT/_build/build.log" 2>&1; then
        log "BUILD FAILED; last lines:"
        grep -E "error:|BUILD FAILED" "$OUT/_build/build.log" | tail -20
        exit 1
    fi
fi
XCTESTRUN="$(ls -t "$DERIVED_ABS"/Build/Products/*.xctestrun 2>/dev/null | head -1)"
APP="$DERIVED_ABS/Build/Products/Debug-iphonesimulator/Watchnow.app"
if [ -z "$XCTESTRUN" ] || [ ! -d "$APP" ]; then
    echo "harness-run: no build in $DERIVED_ABS (run without --skip-build)" >&2
    exit 1
fi
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist" 2>/dev/null) ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist" 2>/dev/null))"
GIT_REV="$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null)$(git -C "$REPO" diff --quiet HEAD -- Watchnow 2>/dev/null || echo '+changes')"
TOOL="$(image_tool)" || { log "could not compile HarnessImage.swift; animation masks skipped"; TOOL=""; }

# ── Per-device helpers ──────────────────────────────────────────────────
device_field() { # udid field  (name | runtime | model | state)
    xcrun simctl list devices -j | /usr/bin/python3 -c '
import json, sys
udid, field = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)
types = {}
for runtime, devices in data["devices"].items():
    for d in devices:
        if d["udid"] == udid:
            if field == "name": print(d["name"])
            elif field == "state": print(d["state"])
            elif field == "runtime":
                print(runtime.rsplit(".", 1)[-1].replace("iOS-", "").replace("-", "."))
            elif field == "model": print(d.get("deviceTypeIdentifier", "").rsplit(".", 1)[-1])
            sys.exit(0)
sys.exit(1)
' "$1" "$2"
}

model_name() { # deviceTypeIdentifier suffix → "iPhone 17 Pro"
    xcrun simctl list devicetypes -j | /usr/bin/python3 -c '
import json, sys
suffix = sys.argv[1]
for t in json.load(sys.stdin)["devicetypes"]:
    if t["identifier"].rsplit(".", 1)[-1] == suffix:
        print(t["name"]); break
' "$1"
}

slugify() { echo "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9.]+/-/g; s/^-+//; s/-+$//'; }

container_prefs() { # udid → the app's preferences plist path
    local container
    container="$(xcrun simctl get_app_container "$1" "$BUNDLE_ID" data 2>/dev/null)" || return 1
    mkdir -p "$container/Library/Preferences"
    echo "$container/Library/Preferences/$BUNDLE_ID.plist"
}

# Seeds the fixture into the installed (never launched) app's own
# preferences file. `simctl spawn … defaults` would write the simulator's
# global domain instead, which a sandboxed app never reads.
seed_fixture() {
    local udid="$1" prefs now b64
    prefs="$(container_prefs "$udid")" || return 1
    cp "$FIXTURE" "$prefs"
    now="$(date +%s)"
    b64="$(printf '%s' "$now" | base64)"
    # "Synced just now" and "here just now": no watchlist sync (it would
    # rewrite where titles stream) and no away-briefing during the tour.
    plutil -insert whatsNewLastSync -data "$b64" "$prefs" &&
    plutil -insert whatsNewLastLaunch -data "$b64" "$prefs" &&
    plutil -convert binary1 "$prefs"
}

run_phase() { # udid slug dir phase test
    local udid="$1" slug="$2" dir="$3" phase="$4" test="$5"
    local log_file="$OUT/_build/$slug-$phase.log" bundle="$OUT/_build/$slug-$phase.xcresult"
    rm -rf "$bundle"
    log "$slug: phase $phase ($test)"
    TEST_RUNNER_HARNESS_OUT="$dir" TEST_RUNNER_HARNESS_FLOWS="$FLOWS" \
    xcodebuild test-without-building \
        -xctestrun "$XCTESTRUN" \
        -destination "id=$udid" \
        -only-testing:"WatchnowUITests/RegressionTourUITests/$test" \
        -parallel-testing-enabled NO \
        -resultBundlePath "$bundle" >"$log_file" 2>&1
    local status=$?
    if [ $status -ne 0 ]; then
        log "$slug: phase $phase: xcodebuild exited $status (see $log_file)"
        grep -E "error:|failed|Failing tests|\*\* TEST" "$log_file" | tail -8 | sed 's/^/    /'
    fi
    return $status
}

finish_device() { # dir — fold the extra frames into masks, move PNGs to png/
    local dir="$1" png name frames
    mkdir -p "$dir/png"
    for png in "$dir"/*.png; do
        [ -e "$png" ] || continue
        name="$(basename "$png" .png)"
        frames=("$dir/_frames/$name".*.png)
        if [ -n "$TOOL" ] && [ -e "${frames[0]}" ]; then
            "$TOOL" anim "$png" "${frames[@]}" -o "$dir/png/$name.anim.png" >/dev/null 2>&1 \
                || log "animation mask failed for $name"
        fi
        mv "$png" "$dir/png/$name.png"
    done
    rm -rf "$dir/_frames"
}

# ── Run each device ─────────────────────────────────────────────────────
overall=0
for udid in "${DEVICES[@]}"; do
    name="$(device_field "$udid" name)" || { log "unknown device $udid"; overall=1; continue; }
    runtime="$(device_field "$udid" runtime)"
    model="$(model_name "$(device_field "$udid" model)")"
    slug="$(slugify "$model")-ios$runtime"
    dir="$OUT/$slug"
    log "device $name ($udid) → $dir"
    rm -rf "$dir"
    mkdir -p "$dir"

    if [ "$ERASE" -eq 1 ]; then
        if [[ "$(echo "$name" | tr '[:upper:]' '[:lower:]')" == *harness* ]]; then
            log "erasing $name"
            xcrun simctl shutdown "$udid" >/dev/null 2>&1
            xcrun simctl erase "$udid" || { log "could not erase $udid"; overall=1; continue; }
        else
            log "not erasing $name: --erase only touches simulators named '…harness…'"
        fi
    fi
    if [ "$(device_field "$udid" state)" != "Booted" ]; then
        xcrun simctl boot "$udid" 2>/dev/null
    fi
    xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
    xcrun simctl ui "$udid" appearance light 2>/dev/null
    xcrun simctl ui "$udid" content_size large 2>/dev/null
    if [ "$KEEP_STATUS_BAR" -eq 0 ]; then
        xcrun simctl status_bar "$udid" override --time "9:41" --dataNetwork wifi --wifiMode active \
            --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 2>/dev/null
    fi

    {
        echo "device: $name"
        echo "udid: $udid"
        echo "model: $model"
        echo "runtime: iOS $runtime"
        echo "app: $APP_VERSION, commit $GIT_REV"
        echo "xcode: $(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
        echo "captured: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "phases: $PHASES${FLOWS:+ (flows: $FLOWS)}"
        [ "$ERASE" -eq 1 ] && echo "erased: yes"
    } >"$dir/_device.txt"

    device_status=0
    if [[ ",$PHASES," == *",onboarding,"* ]]; then
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1
        xcrun simctl uninstall "$udid" "$BUNDLE_ID" >/dev/null 2>&1
        run_phase "$udid" "$slug" "$dir" onboarding testOnboardingTour || device_status=1
    fi
    if [[ ",$PHASES," == *",tour,"* ]]; then
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1
        xcrun simctl uninstall "$udid" "$BUNDLE_ID" >/dev/null 2>&1
        if ! xcrun simctl install "$udid" "$APP" || ! seed_fixture "$udid"; then
            log "$slug: could not install and seed the app"
            device_status=1
        else
            run_phase "$udid" "$slug" "$dir" tour testRegressionTour || device_status=1
        fi
    fi
    xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1
    finish_device "$dir"

    captures=$(ls "$dir"/*.txt 2>/dev/null | grep -v '/_' | wc -l | tr -d ' ')
    failed=$(grep -c "FAILED flow" "$dir/_run-log.txt" 2>/dev/null || true)
    log "$slug: $captures screens captured, ${failed:-0} flow(s) FAILED"
    grep "FAILED flow" "$dir/_run-log.txt" 2>/dev/null | sed 's/^/    /'
    if [ "${failed:-0}" != "0" ] || [ $device_status -ne 0 ]; then overall=1; fi
done

exit $overall
