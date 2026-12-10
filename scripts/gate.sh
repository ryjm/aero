#!/bin/bash
# Usage: bash scripts/gate.sh <booted simulator UDID> <new result directory> [test identifier ...]
# Runs swift test, then AeroTests and AeroUITests against the fake ship. Test identifiers such as AeroUITests/LookShotTests narrow the run to those.
# A batch passes when it built, reported tests, and none failed. Skipped tests do not fail a batch.
set -uo pipefail
[[ $# -ge 2 ]] || { echo 'usage: gate.sh <simulator UDID> <new result directory> [test identifier ...]' >&2; exit 2; }
sim=$1
shift
cd "$(git rev-parse --show-toplevel)"
mkdir -p "$(dirname "$1")"
mkdir "$1" || exit 2
root=$(cd "$1" && pwd)
shift
mkdir "$root/shots"
export TEST_RUNNER_SEER_SHOT_DIR="$root/shots"
unset AERO_SHIP_URL AERO_SHIP_CODE TEST_RUNNER_AERO_SHIP_URL TEST_RUNNER_AERO_SHIP_CODE AERO_PERF
for name in LIVE_GROUPS_URL LIVE_CODE_FILE LIVE_GROUPS_NEST LIVE_GROUPS_FLAG LIVE_QUOTE_POST; do
    unset "$name" "TEST_RUNNER_$name" "SIMCTL_CHILD_$name"
done
[[ ! -e .aero-ship.env && ! -e Tests/AeroKitTests/.aero-perf && ! -e App/AeroUITests/.aero-perf ]] || { echo 'Remove live-test settings before running this gate.' >&2; exit 1; }
live_skip=()
while IFS= read -r arg; do
    [[ -n "$arg" ]] && live_skip+=("$arg")
done < <(python3 scripts/verify-seer-gate.py --skip-live-args)
[[ ${#live_skip[@]} -gt 0 ]] || { echo 'No live Groups tests discovered to skip.' >&2; exit 1; }
if [[ $# -gt 0 ]]; then
    batches=("$@")
else
    batches=(AeroTests AeroUITests)
fi
printf 'head=%s\n' "$(git rev-parse HEAD)"
failed=0
if [[ $# -eq 0 ]]; then
    if (swift build && swift test) >"$root/swift.log" 2>&1; then
        echo 'SUMMARY swift result=Passed'
    else
        echo 'SUMMARY swift result=Failed'
        grep -E 'error:|failed after' "$root/swift.log" | head -20
        failed=1
    fi
fi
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
trap 'kill "$watcher" 2>/dev/null || :; wait "$watcher" 2>/dev/null || :; rm -rf "$root/DerivedData"' EXIT
xcode=(env -u LIBRARY_PATH xcodebuild -project App/Aero.xcodeproj -scheme Aero
       -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$root/DerivedData")
if ! "${xcode[@]}" build-for-testing >"$root/build.log" 2>&1; then
    echo 'SUMMARY build result=Failed'
    grep -E 'error:' "$root/build.log" | sort -u | head -20
    exit 1
fi
for batch in "${batches[@]}"; do
    name=${batch//\//-}
    rc=0
    # Keep input events out of the text log. XCTest includes typed values, even for its local sign-in fixture.
    "${xcode[@]}" test-without-building -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 600 -resultBundlePath "$root/$name.xcresult" \
        "-only-testing:$batch" "${live_skip[@]}" 2>&1 |
        awk '!/Type .* into |SecureTextField|access-code/ { print; fflush() }' >"$root/$name.log" || rc=$?
    if [[ ! -d "$root/$name.xcresult" ]]; then
        echo "SUMMARY $name result=NoResults xcodebuild=$rc"
        failed=1
        continue
    fi
    xcrun xcresulttool get test-results summary --path "$root/$name.xcresult" --compact >"$root/$name.summary.json"
    python3 - "$root/$name.summary.json" "$name" "$rc" <<'PY' || failed=1
import json, sys
summary = json.load(open(sys.argv[1]))
name, rc = sys.argv[2], int(sys.argv[3])
total = summary.get("totalTestCount", 0)
failures = summary.get("failedTests", 0)
counts = " ".join(f"{key}={summary.get(key, 0)}" for key in ("totalTestCount", "passedTests", "failedTests", "skippedTests", "expectedFailures"))
ok = total > 0 and failures == 0 and summary.get("result") in ("Passed", "Skipped")
print(f"SUMMARY {name} result={summary.get('result')} {counts} xcodebuild={rc} verdict={'pass' if ok else 'fail'}")
for failure in summary.get("testFailures", []):
    print(f"FAILED {failure.get('targetName', '')}/{failure.get('testIdentifierString', failure.get('testName', ''))}: {failure.get('failureText', '')[:200]}")
sys.exit(0 if ok else 1)
PY
done
exit "$failed"
