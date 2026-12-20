# Install Weekpace on a Mac

Use this guide when the user asks you to install or update Weekpace. Reading this repository alone should never trigger an install.

## Before you start

- Work in the signed-in user's local Mac session. A cloud terminal or Linux container cannot install this app on their Mac.
- This guide targets **Weekpace 1.6.0 Beta 3** (build 11). It builds from the published source ZIP on macOS 14 or later with Swift 6. The app is signed locally and has no notarized binary.
- Installation needs no GitHub login, provider CLI, API key or administrator access. Leave provider selection, trust prompts and sign-in to the user. Keep credentials, chat history and session files out of your checks.

## Install and verify

For a normal installation, use the **Install with an AI agent** section of the [Beta 3 release](https://github.com/Ashotovich1990/Weekpace-Mac/releases/tag/v1.6.0-beta.3). It links to the versioned installation guide with the exact download URL and SHA-256 checksum. Verify the named archive before extracting it.

If the user explicitly chose to build this checkout, or you are already in the verified Beta 3 source folder, quit Weekpace with ⌘Q and run this block from the folder containing `Package.swift`. An older app must be closed before an upgrade. The installer leaves a newer app in place.

```sh
/bin/bash <<'WEEKPACE'
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ "$EUID" != 0 && "$HOME" == /* && "$HOME" != / && "$(uname -s)" == Darwin ]]
[[ -f Package.swift && -x Scripts/install.sh ]]
app="$HOME/Applications/Weekpace.app"
WEEKPACE_INSTALL_DIR="$HOME/Applications" Scripts/install.sh
Scripts/check-bundle.sh "$app"
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == 1.6.0 ]]
[[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" == 11 ]]
printf 'Verified Weekpace 1.6.0 (build 11) at %s\n' "$app"
WEEKPACE
```

## Finish or report the blocker

- **Verified** — After exit code 0 and the `Verified Weekpace` line, run `open "$HOME/Applications/Weekpace.app"` in the user's desktop session. Report the version, location and launch result. If you cannot open a window, tell the user where to double-click the app.
- **First launch** — Ask the user to choose providers and click **Open dashboard**. Returning users can use **Settings → Providers**. [Provider setup](README.md#choose-your-providers) explains account limits. An unavailable limit does not mean the install failed.
- **Missing tools** — Run `xcode-select --install` once in the desktop session and let the user complete the macOS dialog. Retry after it finishes. If Swift starts but is too old, the user needs updated Command Line Tools or Xcode with Swift 6. If Swift cannot start, report its error and leave any license agreement to the user.
- **App running** — Ask the user to quit Weekpace with ⌘Q and retry. Closing the window leaves the menu bar app running.
- **Existing app fails verification** — Do not open it. To reinstall, let the user move the old app to a separate backup folder and then rerun the block.
- **Other failures** — Stop and report the failing step with a redacted error. Preserve existing files. Never skip a checksum or signature check or disable macOS protections.
