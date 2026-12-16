#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-dist/Weekpace.app}"
[ -d "$app" ] || { echo "Missing app bundle at $app" >&2; exit 1; }
plist="$app/Contents/Info.plist"
plutil -lint "$plist"
exe=$(plutil -extract CFBundleExecutable raw "$plist")
icon=$(plutil -extract CFBundleIconFile raw "$plist")
test -s "$app/Contents/Resources/$icon"
test -x "$app/Contents/MacOS/$exe"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = "local.weekpace.Weekpace"
codesign --verify --strict --verbose=2 "$app"
file "$app/Contents/MacOS/$exe"
