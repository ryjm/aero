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
unset AERO_SHIP_URL AERO_SHIP_CODE TEST_RUNNER_AERO_SHIP_URL TEST_RUNNER_AERO_SHIP_CODE AERO_PERF
# The live Groups checks sign in to a real ship and post, react and mark a real channel read. This gate never runs them.
for name in LIVE_GROUPS_URL LIVE_CODE_FILE LIVE_GROUPS_NEST LIVE_GROUPS_FLAG LIVE_QUOTE_POST; do
    unset "$name" "TEST_RUNNER_$name" "SIMCTL_CHILD_$name"
done
live=('AeroTests/groupsLivePostReactRead()' 'AeroTests/groupsLiveQuote()')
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
     "${live[@]/#/-skip-testing:}")
printf '%q ' "${cmd[@]}"; printf '\n'
rc=0
# Keep input events out of the text log. XCTest includes typed values, even for its local sign-in fixture.
"${cmd[@]}" 2>&1 | awk '!/Type .* into |SecureTextField|access-code/ { print; fflush() }' >"$root/app.log" || rc=$?
if [[ ! -d "$root/app.xcresult" ]]; then tail -40 "$root/app.log"; exit 1; fi
xcrun xcresulttool get test-results summary --path "$root/app.xcresult" --compact >"$root/summary.json"
xcrun xcresulttool get test-results tests --path "$root/app.xcresult" --compact >"$root/tests.json"
python3 - "$root" <<'PY'
import collections, json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
summary = json.loads((root / 'summary.json').read_text())
print({k: summary[k] for k in ('result', 'totalTestCount', 'passedTests', 'failedTests', 'skippedTests')})
for failure in summary.get('testFailures', []):
    print(failure['testIdentifierString'], failure['failureText'])
counts = collections.defaultdict(collections.Counter)
ids = set()
def visit(node, suite=''):
    if node['nodeType'] == 'Unit test bundle' or (node['nodeType'] == 'Test Suite' and suite != 'AeroTests'):
        suite = node['name']
    if node['nodeType'] == 'Test Case':
        counts[suite][node['result']] += 1
        ids.add(node['nodeIdentifier'])
    for child in node.get('children', []):
        visit(child, suite)
for node in json.loads((root / 'tests.json').read_text())['testNodes']:
    visit(node)
# A live Groups case must not even be selected, skipped or not.
live = sorted(i for i in ids if 'groupsLive' in i)
if live:
    sys.exit(f'live Groups cases were selected: {live}')
for name, totals in sorted(counts.items()):
    print(name, dict(totals))
# Xcode can accept an unmatched test selector. Check every declared UI case.
ui = pathlib.Path('App/AeroUITests')
files = ['AeroUITests', 'SeerShotTests', 'SeerAuditPixelTests']
# Traversal has a separate run; this invocation selects the SeerUITests extensions.
files += [p.stem for p in sorted(ui.glob('Seer*UITests.swift')) if p.stem != 'SeerTraversalUITests']
assert 'SeerLibraryUITests' in files
for file in files:
    source = (ui / (file + '.swift')).read_text()
    parts = re.split(r'^\s*(?:(?:final\s+)?class|extension)\s+(\w+Tests)\b', source, flags=re.M)
    if len(parts) == 1:
        sys.exit(f'{file}: no test suite found')
    for suite, body in zip(parts[1::2], parts[2::2]):
        methods = re.findall(r'^\s*(?:@objc\s+)?func (test\w+)\(', body, re.M)
        missing = [m for m in methods if suite + '/' + m + '()' not in ids]
        if not methods or missing:
            sys.exit(f'{file} ({suite}): missing test cases: {missing}')
        print(f'{file}.swift ({suite}): {len(methods)} cases found')
if not counts['AeroTests'] or summary['result'] != 'Passed' or any(c.get('Skipped', 0) for s, c in counts.items() if s != 'AeroTests'):
    sys.exit(1)
PY
exit "$rc"
