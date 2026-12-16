#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
work=$(mktemp -d "$PWD/.build/verify.XXXXXX")
trap 'rm -rf "$work"' EXIT
swift test list > "$work/list"
count=$(grep -c '^Weekpace.*Tests\.' "$work/list")
if [ "$count" -lt 1 ]; then exit 1; fi
swift test --skip-build "$@" 2>&1 | tee "$work/output"
if ! grep -Eq "Test run with $count tests passed" "$work/output"; then
    echo "Incomplete test run. Expected $count passing tests." >&2
    exit 1
fi
echo "Verified all $count discovered tests."
