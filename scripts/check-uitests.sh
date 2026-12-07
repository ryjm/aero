#!/bin/bash
# Usage: bash scripts/check-uitests.sh
# Lints App/AeroUITests (strict element lookups, waits on settled state) and runs the lint and gate unit tests.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
failed=()
for check in scripts/check-uitest-element.py scripts/check-uitest-waits.py scripts/test-check-uitest-waits.py scripts/test-verify-seer-gate.py; do
    python3 "$check" || failed+=("$check")
done
if [[ ${#failed[@]} -gt 0 ]]; then
    echo "check-uitests: ${#failed[@]} of 4 checks failed: ${failed[*]}" >&2
    exit 1
fi
echo 'check-uitests: element lint, wait lint and both unit test suites passed'
