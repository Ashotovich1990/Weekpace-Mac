#!/bin/bash
# Build locally, then replace only a matching Weekpace bundle after verifying the staged copy.
set -euo pipefail
cd "$(dirname "$0")/.."
case "$*" in
    "") build=yes ;;
    --built) build=no ;;
    *) echo "Usage: Scripts/install.sh [--built]" >&2; exit 2 ;;
esac

dir="${WEEKPACE_INSTALL_DIR:-$HOME/Applications}"
mkdir -p "$dir"
dir=$(cd "$dir" && pwd -P)
target="$dir/Weekpace.app"
check_destination() {
    local incoming_plist="$1" installed incoming
    if [ -L "$target" ]; then
        echo "A symbolic link already exists at $target. No files were changed." >&2
        exit 1
    fi
    if [ -e "$target" ]; then
        if [ ! -d "$target" ] || [ "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null || true)" != "local.weekpace.Weekpace" ]; then
            echo "Another item occupies $target. Choose a different install folder." >&2
            exit 1
        fi
        installed=$(plutil -extract CFBundleVersion raw "$target/Contents/Info.plist" 2>/dev/null || true)
        incoming=$(plutil -extract CFBundleVersion raw "$incoming_plist" 2>/dev/null || true)
        if ! [[ "$installed" =~ ^[0-9]+$ && "$incoming" =~ ^[0-9]+$ ]]; then
            echo "Cannot compare Weekpace build numbers. Keeping the installed app." >&2
            exit 1
        fi
        if ! [ "$installed" -le "$incoming" ]; then
            echo "Refusing to replace Weekpace build $installed with build $incoming." >&2
            exit 1
        fi
        if ps -ax -o comm= | grep -Fx "$target/Contents/MacOS/Weekpace" >/dev/null; then
            echo "Quit Weekpace with Command-Q, then run this installer again." >&2
            exit 1
        fi
    fi
}
if [ "$build" = yes ]; then
    check_destination Resources/Info.plist
    Scripts/build.sh
else
    check_destination dist/Weekpace.app/Contents/Info.plist
fi
Scripts/check-bundle.sh dist/Weekpace.app
stage=$(mktemp -d "$dir/.weekpace-install.XXXXXXXX")
cleanup() {
    if [ -d "$stage/previous.app" ] && [ ! -d "$target" ]; then
        mv "$stage/previous.app" "$target" || {
            echo "The previous app was preserved at $stage/previous.app" >&2
            return 1
        }
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
ditto dist/Weekpace.app "$stage/Weekpace.app"
Scripts/check-bundle.sh "$stage/Weekpace.app"
check_destination "$stage/Weekpace.app/Contents/Info.plist"
if [ -d "$target" ]; then mv "$target" "$stage/previous.app"; fi
mv "$stage/Weekpace.app" "$target"
printf 'Installed %s\n' "$target"
