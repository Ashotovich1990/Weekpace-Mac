# Weekpace

**Ship more before your AI plans reset.**

Weekpace is a native Mac app for people who use Codex, Claude Code or Gemini through Google Antigravity CLI. See how much of each plan you’ve used, when it resets and which plan has the most room for your next task.

## Install with an AI agent

Paste this into Codex, Claude Code or another agent with terminal access **on your Mac**.

```text
Install Weekpace on this Mac. Follow the instructions at
https://raw.githubusercontent.com/Ashotovich1990/Weekpace-Mac/main/AGENTS.md
Verify the download, build and open the app, then let me choose my providers and sign in.
```

The [agent guide](AGENTS.md) checks the release ZIP and installs Weekpace in `~/Applications`. You need macOS 14 or later and Swift 6. You can also [install it yourself](#install-the-source-beta).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/DashboardDark.png">
  <img src="docs/images/Dashboard.png" alt="Weekpace showing three weekly limits, reset times, daily targets and a seven-day token chart">
</picture>

_Example data. In this dashboard Claude has 52% left and resets in 32 hours. Weekpace suggests Claude because it has the most unused percentage points per hour before reset._

## Install the source beta

You’ll need **macOS 14 or newer** and **Swift 6** from the [Xcode Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/). If you need the tools, run `xcode-select --install` in Terminal and finish the installer first. This beta builds on your Mac. There is no notarized download.

Download the [Weekpace 1.6.0 Beta 1 source ZIP](https://github.com/Ashotovich1990/Weekpace-Mac/releases/download/v1.6.0-beta.1/Weekpace-1.6.0-beta.1-source.zip), extract it and open Terminal in the extracted folder. You can also use a Git clone. Quit any running copy of Weekpace with ⌘Q before installing.

```sh
Scripts/install.sh && open "$HOME/Applications/Weekpace.app"
```

The installer builds for your Mac, signs the app locally and verifies it before copying it to `~/Applications`. No administrator access or third-party Swift packages are required.

**Upgrading** — Download and extract the new source ZIP or run `git pull --ff-only` in your clone. Repeat the installation steps above. The app keeps your settings and saved readings.

## Choose your providers

Select the tools you want to track and click **Open dashboard**. You can change them under **Settings → Providers**. The app can show local token activity even when a weekly limit is unavailable.

| Plan | How to get account limits |
| --- | --- |
| Codex | Sign in to the Codex CLI. Weekpace reads the [app server rate limits](https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt) and recent Codex session readings. |
| Claude | Sign in to Claude Code and open a project you trust in your home folder. Weekpace reads the English [`/usage` panel](https://code.claude.com/docs/en/commands) in a temporary terminal session. |
| Gemini | Sign in to Google Antigravity CLI 1.5.22 or later with a Google account. Confirm [`agy usage --json`](https://antigravity.google/docs/cli/commands/usage/) shows a Gemini weekly limit. API-key sign-in and the separate `gemini` executable are unsupported. |

## Make sense of the week

<img align="right" width="262" src="docs/images/Menu.png" alt="Weekpace menu bar popover with example usage percentages">

- **Follow the tick.** It marks how much of the week has passed. The 24-hour target spreads the rest of the allowance over the remaining time.
- **Open a plan.** Compare the five-hour limit, model limits and recent pace when available. If a reading drops, check whether the reset time changed.
- **Explore local usage.** Filter by provider, exclude cache reads or show output only. Choose **Folders & weeks** to see where the tokens went.
- **Close the window.** The menu bar stays active. Press ⌘R to refresh or ⌘, for Settings.

<br clear="right">

## Privacy and accuracy

Plan percentages come from your signed-in tools. Local token counts cover activity recorded on this Mac and can include cached input or several accounts. A percentage does not imply a fixed token budget.

Weekpace has no backend or analytics. It reads local sessions for the tools you select and keeps its token index in memory. The CLIs handle authentication and may contact their providers to check limits. Weekpace sends no prompts and never starts coding jobs. You can turn automatic limit checks off and refresh manually.

[How counts, forecasts, resets and local storage work](docs/usage.md) · [First launch](docs/images/Welcome.png) · [Example of a lower reading](docs/images/ReadingChange.png)

## Build and test

```sh
Scripts/test.sh
Scripts/build.sh
Scripts/check-bundle.sh
Scripts/test-install.sh
```

The tests need a graphical macOS session. The test script checks that all discovered tests ran. Set `WEEKPACE_SCREENSHOTS` to an existing absolute directory to save renders with sample data. The installer test uses a temporary folder.

To report a problem, include your macOS, Weekpace and CLI versions and the steps to reproduce it. Omit session logs, authentication files, account identifiers and unredacted screenshots.

Weekpace is an independent project. The providers’ command output and local storage formats can change.

## License

Weekpace is available under the [MIT License](LICENSE).
