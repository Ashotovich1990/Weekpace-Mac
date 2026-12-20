# Weekpace

**Ship more before your AI plans reset.**

Weekpace is a native Mac app for people who use Codex, Claude Code or Gemini through Google Antigravity CLI. See how much of each plan you’ve used, when it resets and which plan to use first to make the most of your weekly allowances.

## Install with an AI agent

Paste this into Codex, Claude Code or another agent with terminal access **on your Mac**.

```text
Install Weekpace on this Mac. Follow the instructions at
https://raw.githubusercontent.com/Ashotovich1990/Weekpace-Mac/541d188def80de2d86f82439f5cc53350251fb34/AGENTS.md
Verify the download, build and open the app, then let me choose my providers and sign in.
```

The [agent guide](AGENTS.md) checks the release ZIP and installs Weekpace in `~/Applications`. You need macOS 14 or later and Swift 6. You can also [install it yourself](#install-the-source-beta).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/DashboardDark.png">
  <img src="docs/images/Dashboard.png" alt="Weekpace showing three weekly limits, reset times, daily targets and a seven-day token chart">
</picture>

_Example data. In this dashboard Claude has 52% left and resets in 32 hours. Weekpace suggests Claude because it has the most unused percentage points per hour before reset._

## Install the source beta

You’ll need **macOS 14 or newer** and **Swift 6**. If the [Xcode Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/) are missing, run `xcode-select --install` in Terminal and complete the macOS dialog first.

1. Quit any running copy of Weekpace with ⌘Q.
2. Copy the [install block](AGENTS.md#install-and-verify) into Terminal and press Return. It checks the ZIP's SHA-256 checksum, builds the app on your Mac and verifies the locally signed bundle. It keeps a newer installation in place.
3. When you see **Verified Weekpace**, open the app.

```sh
open "$HOME/Applications/Weekpace.app"
```

Repeat the steps to upgrade. Weekpace keeps your settings and saved readings. No administrator access or third-party Swift packages are required. This beta has no notarized binary.

<details>
<summary>Inspect the source or build from a clone</summary>

[Download the 1.6.0 Beta 2 source ZIP](https://github.com/Ashotovich1990/Weekpace-Mac/releases/download/v1.6.0-beta.2/Weekpace-1.6.0-beta.2-source.zip). To verify this exact asset, run the following in the download folder and look for `OK`.

```sh
printf '%s  %s\n' '92c144d8f982a3cb76bfd25f2c0d87801503bd99ebe0dbe494a6703f7755e822' 'Weekpace-1.6.0-beta.2-source.zip' | shasum -a 256 -c -
```

GitHub's automatic archives have different checksums. To build from a current clone instead, run `Scripts/install.sh` at the repository root. Use the install block above for upgrades. The Beta 2 installer checks the existing build before replacing it.

</details>

## Choose your providers

Select the tools you want to track and click **Open dashboard**. You can change them under **Settings → Providers**. The app can show local token activity even when a weekly limit is unavailable.

| Plan | How to get account limits |
| --- | --- |
| Codex | Sign in to the Codex CLI. Weekpace reads the [app server rate limits](https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt) and recent Codex session readings. |
| Claude | Sign in to Claude Code in a project you trust under your home directory, such as `~/Projects/example`. Keep trust limited to the project. Weekpace uses an already trusted subfolder to read the English [`/usage` panel](https://code.claude.com/docs/en/commands). |
| Gemini | Sign in to Google Antigravity CLI 1.5.22 or later with a Google account. Confirm [`agy usage --json`](https://antigravity.google/docs/cli/commands/usage/) shows a Gemini weekly limit. API-key sign-in and the separate `gemini` executable are unsupported. |

After a sign-out, the last reading stays visible until its reset. Weekpace leaves that plan out of recommendations until a successful check. Sign in through the tool and press **⌘R**.

If a tool works in Terminal but Weekpace says **CLI not found**, check the [supported install locations](docs/usage.md#when-weekpace-cannot-find-a-cli).

## Make sense of the week

<img align="right" width="262" src="docs/images/Menu.png" alt="Weekpace menu bar popover with example usage percentages">

- **Follow the tick.** It marks how much of the week has passed. The 24-hour target spreads the rest of the allowance over the remaining time.
- **Check short limits before a long task.** Weekpace ranks plans by unused weekly percentage points per hour until reset. A nearly full plan can rank first if its reset is close.
- **Open a plan.** Compare the five-hour limit, model limits and recent pace when available. If a reading drops, check whether the reset time changed.
- **Explore local usage.** Filter by provider, exclude cache reads or show output only. Choose **Folders & weeks** to see where the tokens went.
- **Close the window.** The menu bar stays active, with a thin bar and the same tick for each plan. Press ⌘R to refresh or ⌘, for Settings.

<br clear="right">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/MenuBarDark.png">
  <img width="520" src="docs/images/MenuBar.png" alt="The Weekpace menu bar bars, enlarged. Codex is 67% used with 70% of its week gone, Claude 48% used with 81% gone and Gemini 31% used with 24% gone">
</picture>

_The menu bar item, enlarged, with example data. A bar that stops short of its tick has allowance to spare. A bar that runs past it is ahead of the pace. To show percentages or only the icon, open **Settings → Show in the menu bar**._

The bars are newer than the 1.6.0 Beta 2 download, which shows percentages in the menu bar. To get them now, quit Weekpace and run `Scripts/install.sh` in a clone of this repository.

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
