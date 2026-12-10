#!/bin/bash
# Usage: bash scripts/check.sh
# Runs every source lint and its unit tests: the UI test checks in check-uitests.sh, then the API, isolation,
# unit test wait and comment lints.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
failed=()
bash scripts/check-uitests.sh || failed+=(scripts/check-uitests.sh)
checks=(
    scripts/check-ios17-apis.py
    scripts/check-swift6-isolation.py
    scripts/check-test-waits.py
    scripts/test-check-test-waits.py
    scripts/check-swift-comments.py
    scripts/test-check-swift-comments.py
)
for check in "${checks[@]}"; do
    python3 "$check" || failed+=("$check")
done
if [[ ${#failed[@]} -gt 0 ]]; then
    echo "check: ${#failed[@]} failed: ${failed[*]}" >&2
    exit 1
fi
echo 'check: all lints and their unit tests passed'
