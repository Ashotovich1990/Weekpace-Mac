#!/bin/bash
# Exercise the installer in a disposable directory, never in the real Applications folder.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
root=$(mktemp -d "$PWD/.build/install-test.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
export WEEKPACE_INSTALL_DIR="$root/Applications with spaces"
target="$WEEKPACE_INSTALL_DIR/Weekpace.app"
test -x Scripts/install.sh
test -x dist/Weekpace.app/Contents/MacOS/Weekpace

mkdir -p "$target"
touch "$target/unrelated"
if Scripts/install.sh --built >"$root/log" 2>&1; then exit 1; fi
test -f "$target/unrelated"
mv "$target" "$root/unrelated"
ln -s "$root/unrelated" "$target"
if Scripts/install.sh --built >"$root/log" 2>&1; then exit 1; fi
test -L "$target" && test -f "$root/unrelated/unrelated"
unlink "$target"

Scripts/install.sh --built
Scripts/check-bundle.sh "$target"
plist="$target/Contents/Info.plist"
build=$(plutil -extract CFBundleVersion raw "$plist")
for invalid in "$((build + 1))" "unknown"; do
    plutil -replace CFBundleVersion -string "$invalid" "$plist"
    if Scripts/install.sh --built >"$root/log" 2>&1; then
        echo "Unexpectedly replaced build $invalid." >&2
        exit 1
    fi
    test "$(plutil -extract CFBundleVersion raw "$plist")" = "$invalid"
done
plutil -replace CFBundleVersion -string "$((build - 1))" "$plist"
Scripts/install.sh --built
test "$(plutil -extract CFBundleVersion raw "$plist")" = "$build"
Scripts/install.sh --built
cmp "$target/Contents/MacOS/Weekpace" dist/Weekpace.app/Contents/MacOS/Weekpace
test "$(find "$WEEKPACE_INSTALL_DIR" -maxdepth 1 -name '.weekpace-install.*' | wc -l)" -eq 0
echo "Verified install, upgrade, reinstall and protection of newer builds, unknown versions, unrelated files and symlinks."
