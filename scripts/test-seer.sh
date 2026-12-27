#!/bin/bash
# Usage: bash scripts/test-seer.sh <booted simulator UDID> <new result directory>
set -euo pipefail
[[ $# == 2 ]] || { echo 'usage: test-seer.sh <simulator UDID> <new result directory>' >&2; exit 2; }
sim=$1
cd "$(git rev-parse --show-toplevel)"
mkdir -p "$(dirname "$2")"
mkdir "$2"
root=$(cd "$2" && pwd)
mkdir "$root/shots"
export TEST_RUNNER_SEER_SHOT_DIR="$root/shots"
unset AERO_PERF AERO_FUZZ AERO_BENCH
# The live Groups checks sign in to a real ship and post, react and mark a real channel read. This gate never runs them.
for name in AERO_SHIP_URL AERO_SHIP_CODE AERO_SHIP_NAME AERO_TALLY_PORT AERO_TALLY_CODE AERO_TALLY_CODE_FILE \
            LIVE_GROUPS_URL LIVE_CODE_FILE LIVE_GROUPS_NEST LIVE_GROUPS_FLAG LIVE_QUOTE_POST; do
    unset "$name" "TEST_RUNNER_$name" "SIMCTL_CHILD_$name"
done
live_args=$(python3 scripts/verify-seer-gate.py --skip-live-args)
live_skip=()
while IFS= read -r arg; do
    [[ -n "$arg" ]] && live_skip+=("$arg")
done <<< "$live_args"
[[ ${#live_skip[@]} -gt 0 ]] || { echo 'No live Groups tests discovered to skip.' >&2; exit 1; }
[[ ! -e .aero-ship.env && ! -e Tests/AeroKitTests/.aero-perf ]] || { echo 'Remove live-test settings before running this gate.' >&2; exit 1; }
printf 'head=%s\n' "$(git rev-parse HEAD)"
printf '%s\n' 'swift build && swift test'
(swift build && swift test) >"$root/swift.log" 2>&1 || { tail -80 "$root/swift.log"; exit 1; }
(
    shopt -s nullglob
    while :; do
        for request in "$root"/shots/*.ready; do
            stem=${request%.ready}
            if [[ ! -e "$stem.done" ]]; then
                xcrun simctl io "$sim" screenshot "$stem.png" && touch "$stem.done"
            fi
        done
        sleep 0.15
    done
) >"$root/capture.log" 2>&1 &
watcher=$!
trap 'kill "$watcher" 2>/dev/null || :; wait "$watcher" 2>/dev/null || :' EXIT
# Feature files extend SeerUITests. Xcode discovers their cases in that suite.
cmd=(env -u LIBRARY_PATH xcodebuild build test -project App/Aero.xcodeproj -scheme Aero
     -destination "platform=iOS Simulator,id=$sim" -derivedDataPath DerivedData -parallel-testing-enabled NO
     -resultBundlePath "$root/app.xcresult" -only-testing:AeroTests -only-testing:AeroUITests/AeroUITests
     -only-testing:AeroUITests/SeerUITests -only-testing:AeroUITests/SeerAuditPixelTests
     -only-testing:AeroUITests/SeerShotTests -only-testing:AeroUITests/SeerShotSettleTests
     "${live_skip[@]}")
printf '%q ' "${cmd[@]}"; printf '\n'
rc=0
# Keep input events out of the text log. XCTest includes typed values, even for its local sign-in fixture.
"${cmd[@]}" 2>&1 | awk '!/Type .* into |SecureTextField|access-code/ { print; fflush() }' >"$root/app.log" || rc=$?
if [[ ! -d "$root/app.xcresult" ]]; then tail -40 "$root/app.log"; exit 1; fi
xcrun xcresulttool get test-results summary --path "$root/app.xcresult" --compact >"$root/summary.json"
xcrun xcresulttool get test-results tests --path "$root/app.xcresult" --compact >"$root/tests.json"
python3 scripts/verify-seer-gate.py "$root"
exit "$rc"
