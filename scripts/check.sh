#!/bin/bash
# Usage: bash scripts/check.sh
# Include every source lint and its unit tests, including the UI test checks.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
failed=()
for check in scripts/check-*.py scripts/test-*.py; do
    python3 "$check" || failed+=("$check")
done
if [[ ${#failed[@]} -gt 0 ]]; then
    echo "check: ${#failed[@]} failed: ${failed[*]}" >&2
    exit 1
fi
echo 'check: all lints and their unit tests passed'
