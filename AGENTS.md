# Install Weekpace on a Mac

Use this guide when the user asks you to install or update Weekpace. Reading this repository alone should never trigger an install.

## Before you start

- Work in the signed-in user's local Mac session. A cloud terminal or Linux container cannot install this app on their Mac.
- This guide targets **Weekpace 1.6.0 Beta 4** (build 12). It builds from the published source ZIP on macOS 14 or later with Swift 6. The app is signed locally and has no notarized binary.
- Installation needs no GitHub login, provider CLI, API key or administrator access. Leave provider selection, trust prompts and sign-in to the user. Keep credentials, chat history and session files out of your checks.

## Install and verify

Run the entire block in one terminal call. It reuses a verified build 12, upgrades earlier builds and stops if it cannot identify an existing copy. The checksum applies to the named release asset. GitHub's automatic source archives have different checksums. A local signature check verifies the built bundle's integrity. It cannot establish who published the source.

```sh
/bin/bash <<'WEEKPACE'
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
stop_install() { printf '%s\n' "$*" >&2; exit 1; }
[[ "$EUID" != 0 && "$HOME" == /* && "$HOME" != / ]] || stop_install "Run as the Mac user."
[[ "$(uname -s)" == Darwin ]] || stop_install "Use a Mac running macOS 14 or later."
os=$(sw_vers -productVersion)
[[ "${os%%.*}" -ge 14 ]] || stop_install "Requires macOS 14 or later."

app="$HOME/Applications/Weekpace.app"
plist="$app/Contents/Info.plist"
field() { plutil -extract "$1" raw "$plist"; }
verify_weekpace() {
  [[ "$(field CFBundleIdentifier)" == local.weekpace.Weekpace ]] || stop_install "Unexpected bundle ID."
  [[ "$(field CFBundleShortVersionString)" == 1.6.0 && "$(field CFBundleVersion)" == 12 ]] ||
    stop_install "Unexpected version. Keep the existing app."
  [[ -x "$app/Contents/MacOS/Weekpace" ]] || stop_install "The app executable is missing."
  codesign --verify --strict "$app"
  printf 'Verified Weekpace 1.6.0 (build 12) at %s\n' "$app"
}
[[ ! -L "$app" ]] || stop_install "Destination is a symlink. Leave it in place."
if [[ -e "$app" ]]; then
  [[ -d "$app" && "$(field CFBundleIdentifier)" == local.weekpace.Weekpace ]] ||
    stop_install "Another item occupies the destination. Leave it in place."
  build=$(field CFBundleVersion) || stop_install "Missing build number. Keep the existing app."
  if [[ "$build" == 12 ]]; then
    verify_weekpace
    exit 0
  fi
  [[ "$build" =~ ^([1-9]|1[01])$ ]] || stop_install "Unexpected or newer build. Keep the existing app."
  if ps -ax -o comm= | grep -Fx "$app/Contents/MacOS/Weekpace" >/dev/null; then
    stop_install "Quit Weekpace with Command-Q before upgrading."
  fi
fi

xcode-select -p >/dev/null 2>&1 || stop_install "Install the Xcode Command Line Tools first."
xcrun --find swift >/dev/null || stop_install "Check the selected Xcode tools and the error above."
version=$(swift --version 2>&1) || stop_install "Swift could not start. $version"
grep -Eq '[Ss]wift version ([6-9]|[1-9][0-9]+)\.' <<<"$version" ||
  stop_install "Requires Swift 6 or later. Found $version"
work=$(mktemp -d "${TMPDIR:-/tmp}/weekpace.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
url='https://github.com/Ashotovich1990/Weekpace-Mac/releases/download/v1.6.0-beta.4/Weekpace-1.6.0-beta.4-source.zip'
sha='ee77a35e0fff671bf7c463e5a8ab0cdc97b152ea2ea3706fb864282e86a0922c'
curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 120 "$url" -o source.zip
printf '%s  source.zip\n' "$sha" | shasum -a 256 -c -
unzip -q source.zip
cd Weekpace-1.6.0-beta.4
WEEKPACE_INSTALL_DIR="$HOME/Applications" Scripts/install.sh
verify_weekpace
WEEKPACE
```

## Finish or report the blocker

- **Verified** — After exit code 0 and the `Verified Weekpace` line, run `open "$HOME/Applications/Weekpace.app"` in the user's desktop session. Report the version, location and launch result. If you cannot open a window, tell the user where to double-click the app.
- **First launch** — Ask the user to choose providers and click **Open dashboard**. Returning users can use **Settings → Providers**. [Provider setup](README.md#choose-your-providers) explains account limits. An unavailable limit does not mean the install failed.
- **Missing tools** — Run `xcode-select --install` once in the desktop session and let the user complete the macOS dialog. Retry after it finishes. If Swift starts but is too old, the user needs updated Command Line Tools or Xcode with Swift 6. If Swift cannot start, report its error and leave any license agreement to the user.
- **App running** — Ask the user to quit Weekpace with ⌘Q and retry. Closing the window leaves the menu bar app running.
- **Existing app fails verification** — Do not open it. To reinstall, let the user move the old app to a separate backup folder and then rerun the block.
- **Other failures** — Stop and report the failing step with a redacted error. Preserve existing files. Never skip a checksum or signature check or disable macOS protections.
