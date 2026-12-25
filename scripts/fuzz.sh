#!/bin/bash
# Usage: bash scripts/fuzz.sh [rounds] [filter]
# Runs the package's fuzzers in release, each round with a fresh random seed, and stops at the first round that fails.
# The default is one round of every fuzzer; the filter picks suites or tests by name. AERO_FUZZ_SCALE multiplies the
# cases in a round.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
rounds="${1:-1}"
filter="${2:-FuzzTests}"
if [[ ! "$rounds" =~ ^[1-9][0-9]*$ || $# -gt 2 ]]; then
    echo 'usage: bash scripts/fuzz.sh [rounds] [filter]' >&2
    exit 2
fi
unset AERO_FUZZ_CASE
export AERO_FUZZ=1 AERO_FUZZ_SEED
release=(-c release -Xswiftc -enable-testing)
swift build "${release[@]}" --build-tests || exit 1
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
for ((round = 1; round <= rounds; round++)); do
    AERO_FUZZ_SEED="0x$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
    echo "fuzz: round $round of $rounds, seed $AERO_FUZZ_SEED"
    if ! swift test "${release[@]}" --skip-build --filter "$filter" > "$log" 2>&1; then
        cat "$log"
        echo "fuzz: replay with AERO_FUZZ=1 AERO_FUZZ_SEED=$AERO_FUZZ_SEED AERO_FUZZ_CASE=<case> swift test --filter '$filter'" >&2
        exit 1
    fi
    if ! grep '^FUZZ ' "$log"; then
        echo "fuzz: no fuzzer matches '$filter'" >&2
        exit 2
    fi
done
echo 'fuzz: every round passed'
