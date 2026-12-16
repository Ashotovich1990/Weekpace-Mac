#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Weekpace
bin="$(swift build -c release --show-bin-path)/Weekpace"
mkdir -p dist .build
stage=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Weekpace.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Weekpace"
cp Resources/Info.plist "$app/Contents/"
swift Scripts/Icon.swift "$stage/Weekpace.iconset"
iconutil --convert icns -o "$app/Contents/Resources/Weekpace.icns" "$stage/Weekpace.iconset"
codesign --force --sign - --timestamp=none "$app"
Scripts/check-bundle.sh "$app"
if [ -e dist/Weekpace.app ]; then
    mv dist/Weekpace.app "$stage/previous.app"
fi
mv "$app" dist/Weekpace.app
echo "Built $PWD/dist/Weekpace.app"
