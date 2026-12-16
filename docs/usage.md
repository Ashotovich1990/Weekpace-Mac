# Using Weekpace

- Open Weekpace in your Applications folder. Closing the window leaves the menu bar active. It lists selected tools in this order — **Codex, Claude, Gemini**.
- The dark tick on each bar marks the share of the week that has elapsed. A bar behind the tick means there is room to use more of that plan.
- The daily target shows how much to use in the next 24 hours. On the last day, the card shows the percentage points per hour (pts/h) needed to reach 100% by reset. A short-term limit can pause the target.
- Click a card for the weekly forecast, recent pace, recorded local tokens by category and model, and any additional limits. A full model-specific meter can leave other models available.
- Open a card and choose **Folders & weeks** to compare the current week with the three preceding seven-day periods. Select a period for its working folders and choose **All tokens**, **Exclude cache reads** or **Output only**. Hover over a period for the exact times.
- For the last observed plan percentages from previous weeks, enable **Settings → Remember weekly checks**. Open the provider card and choose **Folders & weeks** after a reset. Each row shows the reset, when Weekpace last saw the meter and how much time remained.
- Choose 7, 14, or 28 days in the chart. Click a provider in the legend to isolate it, then click it again to compare your selected tools. Hover for exact counts and click a column to pin or unpin it. The chart filter changes only the chart.
- Press **⌘R** to refresh, **⌘,** for settings, **⌘1** to show the dashboard, or **⌘Q** to quit.

## Choosing providers

Weekpace looks for command-line tools when you first open it. It checks executable paths before you choose a provider. **Detected** means that Weekpace found the executable. Sign in to the tool itself for account limits. If a tool is missing, you can still select it and see compatible local logs. For a fresh install choose at least one provider, then press **Open dashboard**.

Use **Settings → Providers** to enable or disable tools later. To switch from one provider to another, enable the new one first. Turning off a provider removes it from the dashboard, the menu, the chart and the recommendation. Weekpace skips its local files and account checks on subsequent refreshes. A check already running may finish. Your last saved reading and any optional history for that provider remain on your Mac.

![First launch with Codex and Claude detected and Gemini turned off](images/Welcome.png)

## When Weekpace cannot find a CLI

Weekpace looks for executables named `codex`, `claude` and `agy`. It checks these folders in order.

1. `~/.local/bin`, `~/.npm-global/bin`, `~/.volta/bin`, `~/.bun/bin`
2. `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`

Run `command -v claude` in Terminal, substituting `codex` or `agy` as needed. Compare the result with this list. A shell alias or a tool installed only inside a version manager such as `nvm` can work in Terminal and still be missing in Weekpace. A launcher that depends on `node` also needs to find it in these folders. When you install or update a CLI, use its supported installer and reopen Weekpace. You can use local counts without signing in to a new service.

For Claude, Weekpace selects the shortest previously trusted project path under your home folder. Keep trust limited to projects you recognize. An agent installing Weekpace should leave project trust and any macOS permission prompts to you.

## Reading the numbers

Weekpace divides each plan's unused weekly percentage points by its hours until reset. A plan with 6% left and 2 hours to go ranks ahead of a plan with 80% left and 100 hours to go (3 versus 0.8 points per hour). That ranking helps you use expiring allowance. Before a long task, check the five-hour and model limits too. A short window at 95% can still leave its plan in first place. At 100% it pauses the target.

Open a provider card to compare the rate needed until reset with your recent pace. Weekpace does not run work for you or buy additional usage.

**Projected at weekly pace** estimates the final percentage using the average rate since the week began. It appears after six hours. **Projected at recent pace** uses the rate between the latest reading and the oldest compatible reading from the past three hours, at least an hour apart. Both projections assume the rate holds until reset and stop at 100%. Rounded provider percentages can make short-term estimates jump. Equal readings show “No visible change” without a recent projection.

The recent comparison uses the same provider, source, meter and reset time. A reset change or a decrease in usage starts a new comparison for that source. The app keeps the short history in memory and can use the last saved reading when it restarts. Refresh frequency is unchanged. If you switch accounts with the same reset time, the provider data may look continuous.

**Weekly percentages** come from the signed-in tools. Codex uses the [app server rate-limit method](https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt) and recent Codex session events. Claude Code uses the [built-in usage panel](https://code.claude.com/docs/en/commands) in an ephemeral terminal session. Gemini uses [Google’s quota command](https://antigravity.google/docs/cli/commands/usage/). The dashboard does not infer a fixed token allowance from those percentages.

**Token counts** include fresh input, cache writes, cache reads and output logged on this Mac. They can include multiple local projects or accounts. Activity in a browser, on another device, in deleted sessions, or in unlogged requests may be missing. Cache reads can dominate raw totals. Choose **Exclude cache reads** to see input, cache writes and output together.

**Folder shares** use the local total for the selected period. The app takes only the last folder name from the working directory recorded with a session or response. Folders with identical names are combined. Your home directory appears as **Home**, and requests without usable folder information stay in the total under **Folder unavailable**. A session can work on several projects from the same directory, so these shares are approximate project attribution.

**Previous periods** count back in seven-day steps from the start of the current provider week. Without a valid weekly reset, the comparison starts with the last seven days. Earlier periods show local tokens only. Historical plan percentages and reset changes cannot be reconstructed from these logs.

For the selected providers, the reader looks in `~/.codex/sessions`, `~/.codex/archived_sessions` and `~/.claude/projects`, including nested agent logs. Modern Codex response records take priority over mirrored counters. Older cumulative counters use the session ID, timestamp and total to recognize an archived copy of the same activity. Without an ID, Weekpace recognizes a byte-for-byte archive copy with the same filename. Archive-only activity is still shown. Claude message IDs identify repeated response blocks. The app treats cached input and reasoning as subsets when the corresponding totals already include them.

**Model limits** overlap with the account limit. For example, using Fable counts toward both Fable and Claude overall. Each weekly target uses its own reset clock. When a model limit reaches 100% and the account still has room, the app points out that other models may remain available. It suppresses the target when a reading is stale, the overall week is exhausted, or a short-term limit blocks the plan. A 5-hour window shows its remaining share and reset time.

## When a weekly percentage goes down

Click the card to compare the readings. Weekpace compares the same meter from the same source over the past three hours. It restarts the pace calculation after a decrease. A note is kept in memory for up to three hours and can disappear sooner if the source, meter or window changes.

| What you see | What Weekpace observed |
| --- | --- |
| Lower reading | Usage fell while the reported reset time stayed the same. Account changes and provider adjustments can look alike. |
| Reset time moved | The provider supplied a different reset time before the earlier window ended. |
| New week | The earlier reset time had passed when the new, lower reading arrived. |

<img src="images/ReadingChange.png" width="430" alt="Example showing a drop from 64% to 12% with an unchanged reset time">

## Gemini setup and coverage

Sign in to Google Antigravity CLI (`agy`, version 1.5.22 or later) with a Google account. Run `agy usage --json` to verify that the **Gemini Models** group reports a weekly limit, then refresh Weekpace with **⌘R**. Google does not provide this command for API-key sign-ins. The integration targets `agy` and its local data format.

Weekpace converts the remaining fraction for each Gemini limit into the percentage used. Select the Gemini card to see both the weekly and five-hour limits when available, with their individual reset times. The command’s own token count is unrelated to your quota. Other model groups in Antigravity do not contribute to the Gemini card.

Local counts come from read-only queries of usage metadata in `~/.gemini/antigravity-cli/conversations/*.db`. Weekpace matches response IDs, dates and token counters across the metadata tables. It counts each response once, including thinking tokens already in output. The optional `conversation_summaries.db` supplies a working folder when a single local workspace is known. The reader does not query message bodies. The [local storage format](https://github.com/miiiiiiich/agent-walker/blob/main/docs/agy.md) is internal to the CLI and may change. Missing or unreadable records can leave gaps in local totals without affecting the account percentages.

## Remembering completed weeks

**Remember weekly checks** is off by default. If you enable it, Weekpace keeps the latest fresh percentage, observation time and reset time for each supported weekly meter in macOS preferences. It can use a fresh reading already on screen when you enable the setting. It does not perform additional checks. Turning the setting off clears this history and leaves the usual latest reading and settings in place.

The history covers resets from the past 28 days, up to four completed weeks plus one active week per meter. It shows Codex, Claude overall, Gemini and separate Fable, Opus and Sonnet meters when explicitly reported. Model meters overlap with Claude overall. Each meter uses its own reset time. If a provider revises a weekly reset by up to 24 hours, Weekpace treats those two reset times as the same week and keeps the latest reading. The app omits weeks with no saved check. It prunes expired entries at launch and on refresh.

A last observation can precede the end of the week. If the app was closed or the provider could not report a reading, additional usage may have occurred. These are device-local observations. Weekpace has no account identifiers and cannot distinguish two logins for the same provider. Clear this history before switching accounts.

## Refresh and privacy

Weekpace checks local files about once a minute while open and less often when closed. The app checks account limits approximately every 15 minutes while open and every 30 minutes in the background. Turn automatic limit checks off in Settings for manual checks only. The local file reader remains active.

Weekpace stores settings, the most recent limit readings and any optional weekly history in its macOS preferences. It reads session files locally and keeps the working token index in memory. It does not copy chat text into a database, inspect login secrets, modify CLI settings or send model prompts. The CLIs use their own signed-in sessions and may contact their providers.

For Claude, Weekpace reads project trust flags from `~/.claude.json` to choose an already trusted working folder. It runs in safe mode, disables project tools and uses [Claude Code’s temporary-session option](https://code.claude.com/docs/en/env-vars) to avoid adding refreshes to prompt history. It will not approve a trust prompt. The terminal reader expects the English usage screen and can require an update if the CLI changes that screen.

Weekpace waits for the usage panel to settle. If a visible limit is missing its percentage or reset time, Weekpace keeps the previous reading and excludes it from recommendations after a failed refresh. When a clock change repeats a local time, Weekpace uses the next matching instant within that limit’s window. A missing hour leaves the panel unreadable until the CLI provides a valid time.

If the dashboard shows a last-known reading, check its time in the detail view. Stale readings are excluded from prioritization. Once a weekly limit expires, the dashboard shows seven days of local activity until it gets a new reset. Check sign-in in the affected CLI and press **⌘R** to retry.
