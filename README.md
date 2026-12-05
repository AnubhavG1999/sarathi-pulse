# Sarathi Pulse

A native macOS menu bar app that shows what your Hermes Agent is doing right now, read-only, from the files Hermes writes.

## Screenshots

| | Dark | Light |
| --- | --- | --- |
| Dollars (no billing file) | ![Panel, dark](docs/screenshots/panel-dark.png) | ![Panel, light](docs/screenshots/panel-light.png) |
| Claude subscription | ![Plan, dark](docs/screenshots/panel-plan-dark.png) | ![Plan, light](docs/screenshots/panel-plan-light.png) |
| API-key fallback | ![Fallback, dark](docs/screenshots/panel-fallback-dark.png) | ![Fallback, light](docs/screenshots/panel-fallback-light.png) |

Menu bar item per mode (plan, plan at 80%, API-key fallback, dollars):

![Menu bar item per billing mode](docs/screenshots/menubar-plan.png)

Every status dot shape, colour and ripple frame (a QA sheet; it includes combinations the app never shows), and the "Hermes not found" card:

![Menu bar icons](docs/screenshots/menubar-icons.png)
![Hermes not found](docs/screenshots/notfound.png)

## Features

- A status dot in the menu bar whose shape and colour show what Hermes is doing, with a ripple while it is busy.
- A panel with Right now, Helpers, Coming up, Health, and Spend or Plan usage.
- A mouse-only gateway restart for the standard `~/.hermes` folder.
- Liquid Glass panel on macOS 26 (blur material on macOS 14 and 15), light and dark.
- VoiceOver labels, keyboard navigation, Reduce Motion, Reduce Transparency, Increase Contrast. Open at login.

### Three billing modes

The mode comes from the optional `notes/pulse_billing.json` (see [How it connects](#how-it-connects)). Without it, Pulse is always in dollars mode.

| Mode | When | Menu bar text | Panel |
| --- | --- | --- | --- |
| Dollars | no billing file, file older than 15 minutes, or `mode: "unknown"` | spend today | Spend: today, tokens, 7 day sparkline, optional daily budget |
| Plan | `mode: "subscription"` | the most-used plan window, for example "9%" | Plan usage: one bar per window with reset time, a weekly pace chart, and "API value today" |
| Fallback | `mode: "api_key"` with an active `fallback` | API-key spend, amber | Spend for the API key only, then "On API key · plan limit until ..." in amber and the last known plan windows, dimmed |

The menu bar text appears only with "Show spend in menu bar" on. Plain `mode: "api_key"` without a fallback looks like dollars mode, with spend and the budget limited to the API key.

### Panel

Left-click the dot to open the panel. Right-click (or Control-click) for Refresh now, Settings..., About Sarathi Pulse and Quit. Click a section title to collapse it; the choice is remembered.

**Header.** The state word, the latest session's model ("No model yet" if none), and today's spend (with " / $8" when "Show daily budget" is on; amber at the budget, red at 125%). In plan mode it shows the most-used window instead, for example "9% week" (amber at 80% or more; "Plan" until usage is reported).

**Right now.** One card, the first that applies:

| Card | Shown when | Content |
| --- | --- | --- |
| Pulse note | `notes/pulse.json` is fresh | `now`, `detail`, progress from `step`, "eta ...", elapsed since `started_at`; an active `pulse_auto.json` label as a second line |
| Auto pulse | `notes/pulse_auto.json` is fresh and not `idle` | its label, elapsed since `since`, "+N more" for several sessions |
| Live session | a chat was active in the last 90 s | "Using <tool>" or "Thinking...", "<source> session" |
| Claude Code build | a `claude` process is running | "Building <folder>" |
| Scheduled job | a job started within 60 s | "Running <job>" |
| Helpers | only helper sessions are live | "N helpers working" |
| Stale pulse | `pulse.json` is 15 minutes to 2 hours old | the note, dimmed, "Last update ..." |
| Idle | nothing else | "Nothing running. Quiet." and "Last active ..." |

Click any card but Idle for a details drawer (elapsed, started, step, ETA, source, activity, last update).

**Helpers.** Up to 6 rows, then "+N more": helper sessions (`source = subagent`), Claude Code builds (labelled by working folder) and background processes from `processes.json` (at most 5, with running ones kept when there are more; shell scripts are listed as "script"). Click a row for details. Hidden when empty.

**Coming up.** The next 3 enabled jobs in `cron/jobs.json` scheduled in the future, excluding "every ..." schedules, with a countdown. "No schedule data" if the file is missing, "Schedule unreadable" if it cannot be parsed.

**Health.**
- Gateway: Up (with uptime), Down or Unknown, and the restart pill (see [Privacy and safety](#privacy-and-safety)).
- Background watchers: enabled "every ..." jobs, "all OK" or "N failing".
- Each enabled job whose last run failed, in red.
- "N chats locked" (only with `notes/locked.json`).
- "Memory recalls N · Blocked N today" (only with `logs/sarathi-graph.log`).
- A red dot by the title when the gateway is down or a job has failed.

**Spend** (dollars and API-key modes). A 7 day sparkline (faint gridlines, the week's highest day and $0 on the right, and the budget line when shown) and "Today $5.60 · Fresh 268 · Out 61k · Cached 20M": Fresh is new input tokens, Out is output tokens, Cached is history re-read from cache. An info glyph marks a partial day (the app started mid-day or was off across midnight).

**Plan usage** (plan mode, replaces Spend). One row per window (Session, Week, Opus week, ...) with a bar, the percentage and "resets in 2h 30m" or "resets Fri 2:13 PM"; "reset · waiting for update" once the reset time has passed. Usage older than 30 minutes is dimmed ("as of 40m ago"); older than 6 hours it is hidden. Below the rows, a chart of used % (0 to 100%) against a dotted even-pace diagonal; above the diagonal means faster than an even pace. It has a y axis (faint gridlines every 25%, 0/50/100% labels on the right), day labels along the bottom for a weekly window (hour ticks for a 5 hour window, in your locale and time zone), and a dot at now with its value ("42%"), which turns amber when above pace or at 80%. It appears once there are two readings. The last line, "API value today $1.91 · ...", is what today's subscription turns would cost at API list prices, from Hermes's own estimates. It is not money spent.

**Footer.** Hermes (opens the Hermes desktop app), Logs (reveals `<Hermes folder>/logs` in Finder), Quit, and the gear for Settings.

**Keyboard** (panel open): Tab, Shift-Tab and arrows move focus; Return or Space activates; R refreshes; Esc cancels a restart confirmation, closes a drawer or closes the panel; Command-, toggles Settings; Command-Q quits. The restart pill is never reachable from the keyboard.

## Status dot legend

| State | Shape | Ripple | Chosen when (first match wins) |
| --- | --- | --- | --- |
| Problem | larger dot with a white "!" | no | the gateway is down, a job failed (`last_status: error`) within the past 2 hours, or `state.db` failed to read 3 polls in a row |
| Building | dot with a small white square | yes | a Claude Code process is running |
| Working | solid dot | yes | a fresh `notes/pulse.json` (15 min), a fresh `pulse_auto.json` (10 min) with state `tool`, a live helper session, a live chat whose last activity is a tool, a job started within 60 s, or a running background process from `processes.json` (any command, including shell scripts; finished or reused pids do not count) |
| Thinking | dot with a hollow centre | yes | a live chat (activity in `state.db` within 90 s), or a fresh `pulse_auto.json` with state `thinking` |
| Idle | plain dot | no | none of the above |

| Colour | Meaning |
| --- | --- |
| Green | normal |
| Amber | the daily budget is reached ("Show daily budget" on), the gateway restarted within 60 s, a plan window is at 80% or more, or Hermes fell back to the API key. The shape still shows the state. |
| Red | Problem only |

Moving to a busier state, or to Problem, is immediate. Moving to a calmer state needs the new state on 2 polls in a row and at least 6 seconds. With Reduce Motion, or "Animate icon" off, the ripple does not move. With no Hermes folder, the dot is green Idle and the panel shows "Hermes not found".

## What needs what

Pulse was written alongside one particular Hermes setup. Rows marked "No" rely on files stock Hermes does not write. All are optional: when the file is missing, the row is hidden or Pulse falls back to `state.db`.

| Feature | Stock Hermes? | Needs |
| --- | --- | --- |
| Status dot, live sessions, helpers, model, spend | Yes | `state.db` |
| Coming up, background watchers, failed jobs | Yes | `cron/jobs.json` |
| Gateway row and uptime | Yes | `gateway.pid` (a pid, or JSON with `"kind": "hermes-gateway"`); optionally the `gatewayPatterns` preference |
| Background processes in Helpers | Yes | `processes.json` |
| Gateway restart | Yes | the `hermes` CLI; only for `~/.hermes` |
| Hermes button | Yes | the Hermes desktop app (`com.nousresearch.hermes`), or a source build at `~/.hermes/hermes-agent/apps/desktop/release/mac-arm64/Hermes.app` |
| Plan usage, API-key fallback | No | `notes/pulse_billing.json`, written by the included [billing writer](#billing-writer-optional) |
| "Right now" from a status note | No | `notes/pulse.json`, written by your own agent, skill or script |
| "Right now" from automatic activity | No | `notes/pulse_auto.json`, written by your own plugin or hook |
| Locked chats | No | `notes/locked.json`, from your own allowlist or blocking setup |
| Memory recalls / blocked | No | `logs/sarathi-graph.log` (see [Memory log](#memory-log)) |
| Claude Code builds | n/a | any running `claude` process (binary or `@anthropic-ai/claude-code`) |
| Liquid Glass panel | n/a | macOS 26 |

## Install

Requires macOS 14 or later.

Download the zip from Releases, drag Sarathi Pulse to Applications, and on first launch right-click it and choose Open (it is ad-hoc signed, not notarized).

Or build from source (Apple silicon, Swift 6 toolchain):

```
./build.sh
```

This creates `build/Sarathi Pulse.app` (version 1.2.1, build 1 unless `VERSION` / `BUILD` are set), ad-hoc signed.

### Billing writer (optional)

`scripts/pulse_billing.py` writes `notes/pulse_billing.json` for plan and fallback modes. It runs as a Hermes no-agent cron job, under Hermes's own Python, and prints nothing (so the job never sends a message).

```
cp scripts/pulse_billing.py ~/.hermes/scripts/
hermes cron create "every 5m" --no-agent --script pulse_billing.py --name pulse-billing
```

With a custom `HERMES_HOME`, copy it to `$HERMES_HOME/scripts/` instead (Hermes only runs scripts from there). The job appears under Health as one more background watcher. It reports a mode only when Hermes's active provider is `anthropic` with the default `fill_first` pool strategy; otherwise it writes `mode: "unknown"` and Pulse shows dollars.

## Settings

Open from the gear, Command-, in the panel, or Settings... in the right-click menu. Settings slide open under the footer as one more section, with a switch or a - / + stepper on each row; click a switch row anywhere (the budget and folder rows respond only to their buttons), or Tab to a control and press Return or Space:

- Show daily budget, and the amount ($1 to $500 in $1 steps, default $8). Not used in plan mode; in API-key mode it applies to API-key spend only.
- Show spend in menu bar (titled "Show spend or plan usage in menu bar" once a billing file has named a mode)
- Animate icon (the ripple)
- Open at login (may need approval in System Settings > Login Items)
- Hermes folder: Choose... (must contain `state.db`) and Reset

The plan warning level is fixed at 80%. Two preferences have no UI (`defaults write com.sarathi.pulse <key> ...`): `hermesPath` (the `hermes` binary used for restart) and `gatewayPatterns` (strings that must all appear in a process command line for it to count as the gateway when `gateway.pid` does not identify it).

## How it connects

The Hermes folder is, in order: `--root` (QA only), the folder saved in Settings, `HERMES_HOME`, then `~/.hermes`. It counts only if it contains `state.db`. A saved folder that disappears is cleared, with a notice.

| File | Use |
| --- | --- |
| `state.db` | sessions and costs (required; opened read-only) |
| `cron/jobs.json` | scheduled jobs |
| `gateway.pid` | gateway process |
| `processes.json` | background processes |
| `notes/pulse.json`, `notes/pulse_auto.json` | status notes |
| `notes/locked.json` | locked chats (a JSON array or object; only the count is shown) |
| `notes/pulse_billing.json` | billing mode and plan usage |
| `logs/sarathi-graph.log` | memory counts |

Pulse also lists running processes (through libproc, without spawning `ps`) to check the gateway and find Claude Code. All text from these files is reduced to one safe line and truncated.

### `notes/pulse.json`

```json
{"now": "Drafting the weekly summary", "detail": "Collecting this week's notes",
 "started_at": 1789999700, "step": "3/7", "eta": "5m", "updated_at": 1789999940}
```

`now` is required and must be non-empty after trimming (max 60 characters); a note with an empty `now` is ignored, as if the file were missing. To clear a note, delete the file. `detail` max 80 (an empty `detail` counts as none); `step` is `n/total` with `0 <= n <= total`; `eta` max 20. `updated_at` falls back to the file's modification time. Fresh within 15 minutes, ignored after 2 hours. `updated_at` more than 2 minutes in the future is ignored. Dates here and below may be epoch seconds, epoch milliseconds or ISO 8601.

### `notes/pulse_auto.json`

```json
{"state": "tool", "label": "Searching files", "tool": "search_files", "since": 1789999800,
 "updated_at": 1789999990, "sessions": 2}
```

`state` (`tool`, `thinking` or `idle`) and `updated_at` are required. `label` and `tool` are shown only if they are plain text (letters, spaces, colon, hyphen, up to 40 characters); otherwise `label` becomes "Working" and `tool` is dropped. `sessions` defaults to 1, clamped to 0 to 99. `sessions: 0` with `state: "tool"` means busy with no live turn (for example a background job): it shows as Working with no "+N more". Fresh within 10 minutes. `updated_at` more than 2 minutes in the future is ignored.

### `notes/pulse_billing.json`

| Field | Type | Required | Rules |
| --- | --- | --- | --- |
| `version` | int | yes | Must be `1`, else the file is ignored. |
| `updated_at` | date | yes | When the writer last decided the mode. |
| `mode` | string | yes | `subscription`, `api_key` or `unknown` (case-insensitive; anything else is `unknown`). |
| `provider` | string | no | Display only, max 24 characters. `anthropic` makes tooltips say "Claude plan". |
| `label` | string | no | Kept only if letters, digits, space, `.`, `_` or `-` (1 to 32 characters) with no `@`. |
| `fallback` | object or null | no | `{active, since, until, reason}`, used only with `mode: "api_key"` and `active: true`. `reason`: `five_hour`, `seven_day`, `seven_day_opus`, `seven_day_sonnet`, `rate_limit`, `auth` or `other` (anything else is `other`). |
| `usage` | object or null | no | `{fetched_at, windows: [...]}`; `fetched_at` required. At most 6 windows are read. |
| window `id` | string | yes | `^[a-z0-9_]{1,24}$`. Known: `session`, `week`, `opus_week`, `sonnet_week`. |
| window `label` | string | no | Max 24 characters. Defaults to "Session", "Week", "Opus week", "Sonnet week", else the id. |
| window `used_percent` | number | yes | A percentage, clamped to 0 to 100 (values of 1 or less are not rescaled). Non-finite drops the window. |
| window `resets_at` | date | no | |
| window `period_seconds` | number | no | Defaults: `session` 18000, other known ids 604800. Unknown ids without it get no chart. |

```json
{"version": 1, "updated_at": "2026-12-04T17:20:00Z", "mode": "subscription",
 "provider": "anthropic", "label": "Claude subscription", "fallback": null,
 "usage": {"fetched_at": "2026-12-04T17:17:22Z",
   "windows": [
     {"id": "session", "label": "Session", "used_percent": 41.0, "resets_at": "2026-12-04T20:00:00Z", "period_seconds": 18000},
     {"id": "week", "label": "Week", "used_percent": 9.0, "resets_at": "2026-12-10T12:00:00Z", "period_seconds": 604800}]}}
```

A fallback keeps the last known `usage` block:

```json
{"version": 1, "updated_at": 1796400060, "mode": "api_key", "provider": "anthropic", "label": "API key",
 "fallback": {"active": true, "since": 1796400000, "until": "2026-12-04T20:00:00Z", "reason": "five_hour"},
 "usage": {"fetched_at": "2026-12-04T17:17:22Z", "windows": [{"id": "session", "used_percent": 100}]}}
```

- The file counts while `updated_at` is at most 15 minutes old (three missed 5-minute ticks) and at most 2 minutes in the future. A file over 64 KB or with bad JSON is treated as missing, never as a Problem.
- Window usage (by `fetched_at`) is live up to 30 minutes, dimmed up to 6 hours, then hidden.
- The menu bar number is the most-used window that has not reset (ties go to the shorter window, then file order).

**Reference writer** (`scripts/pulse_billing.py`). Decides the mode from the credential Hermes would pick next, using Hermes's credential pool API (`load_pool`), so it can lag a rotation by up to one tick. Reads plan usage with Hermes's `fetch_account_usage("anthropic")`, at most every 10 minutes on the subscription plus once when a fallback starts. Writes only generic labels ("Claude subscription", "API key"), never pool labels or tokens. If a tick fails it writes `mode: "unknown"` rather than leave an old mode on screen. Besides the billing file it keeps `cache/pulse_billing_state.json` and a failure log at `logs/pulse_billing.log`. Like any Hermes process, loading the pool can persist `auth.json`, and checking availability can prune a dead manual credential older than 24 hours; that is Hermes behaviour, not something the writer adds. The writer, not Pulse, touches Hermes credentials.

### Memory log

`logs/sarathi-graph.log` is written by the author's own memory-provider plugin. Any plugin can feed the row by appending one JSON object per line:

```json
{"event": "recall", "ts": "2026-12-04T09:15:00Z"}
{"event": "recall_denied", "ts": 1796375700}
```

`event` must be `recall` or `recall_denied`. The timestamp may be in `ts`, `time`, `timestamp` or `at`; without one, the file's modification date is used. Only today's lines count. Lines over 64 KB are skipped, and only the last 1 MB is read at startup.

## Privacy and safety

- Read-only towards Hermes. Never reads message text. No network access (the "About Hermes Agent" button on the not-found card opens the Hermes website in your browser).
- Writes only its preferences and its spend history in `~/Library/Application Support/SarathiPulse` (`spend.json`, or `spend-<hash>.json` for a custom folder; files for folders unused for 30 days are removed), plus a temporary file for the restart command's error output. The history holds numbers only: per-day dollar and token totals (also split by billing mode), hashed session ids and, with a billing file, hourly plan percentages per window id for 8 days.
- Gateway restart: only for `~/.hermes`; needs a real mouse click, a confirmation click within 3 seconds, and has a 30 second cooldown. Never available from the keyboard or VoiceOver (run `hermes gateway restart` in a terminal instead).
- The `hermes` binary is looked up in: your `hermesPath` preference (if it is a file named `hermes` outside any folder you chose), `~/.hermes/hermes-agent/.hermes/bin/hermes`, `/opt/homebrew/bin/hermes`, `/usr/local/bin/hermes`, and last `command -v hermes` in a login shell (`zsh -lc`), which loads your shell profile. Both `hermesPath` and the shell lookup trust your user environment.
- The Hermes and Logs buttons never open anything from a folder you chose. Logs only reveals a folder in Finder; Hermes opens the app found by its bundle identifier.

## Cost

| Part | Model tokens | Network | Other cost |
| --- | --- | --- | --- |
| The app | 0 | none | reads local files every 1.5 s with the panel open; closed, every 2 s while a chat is live, else every 5 s |
| Billing writer (every 5 min) | 0 | at most one usage request every 10 min on the subscription, plus at most one per fallback | a short Python run per tick |
| Status notes (`pulse.json` etc.) | small, depends on your setup | none from Pulse | written by your agent, not by Pulse |

- **App CPU.** Measured on a release build: panel closed about 0.4%; panel open about 1.2% on idle data and 1.6% on an active card once number animations settle. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- **Billing writer.** No-agent cron jobs never start an agent or call a model (`cron/scheduler.py` in Hermes). The usage request is a GET to Anthropic's OAuth usage endpoint (`/api/oauth/usage`), an account-limits read, not a model request: it sends no prompt and generates no tokens. We did not find documentation stating whether it counts toward plan limits.
- **Status notes.** They cost whatever your agent spends writing them. If it writes `pulse.json` with a tool call at each step, that is a few dozen tokens per update: small, but it depends on your setup.

## Troubleshooting

- **"Hermes not found".** No folder with `state.db`. Use "Choose Hermes folder..." on the card, set `HERMES_HOME`, or install Hermes Agent into `~/.hermes`.
- **A row is missing.** Rows backed by optional files hide when the file is absent; Helpers hides when nothing runs; Coming up hides with no future non-"every" job. See [What needs what](#what-needs-what).
- **No restart pill.** It appears only when the folder is exactly `~/.hermes`. "hermes not found" on the pill means the CLI was not in the locations above: set `hermesPath`, or use "Copy command" and run it in a terminal.
- **Spend seems low, or shows an info glyph.** Today's total counts only spend seen since the app started watching; it is complete from the next midnight. Claude Code builds are not included.
- **Dollars instead of plan usage.** `notes/pulse_billing.json` is missing, older than 15 minutes (writer not running), or says `unknown` (provider is not `anthropic`, or the pool strategy is not `fill_first`). Check `logs/pulse_billing.log`.
- **Spend split around a mode switch.** Spend is attributed to the mode at the moment it is seen, so it can be one poll off. If the billing file goes stale on the subscription, the display returns to dollars after 15 minutes but new spend counts as plan use for one more hour, then as API-key spend. In API-key mode the token counts are all of today's tokens, subscription turns included.
- **Working while nothing seems to run.** Check `notes/pulse.json` (delete it to clear a manual note) and the panel's details drawer for the source.
- **Upgrading from 1.0.0.** History is kept; every earlier day counts as API-key spend, as before.

## Development

```
swift build
swift test --disable-sandbox
./build.sh
python3 -m unittest scripts/test_pulse_billing.py
```

`PulseCore` holds the pure, tested logic; `SarathiPulse` is the AppKit/SwiftUI shell. No third-party dependencies. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [CONTRIBUTING.md](CONTRIBUTING.md).

Render the panel from fixtures, without touching a real Hermes folder:

```
.build/debug/SarathiPulse --render-preview out.png --root fixtures/hermes \
  [--appearance dark|light] [--backdrop light|dark|photo] [--now <epoch>]
```

- `--root` is required. `fixtures/hermes-plan` and `fixtures/hermes-fallback` add a billing file; `--seed-history fixtures/variants/plan_history.json` gives the plan chart a line (in memory only).
- `--settings` renders the panel with Settings open (preview only; `scripts/render_previews.sh` produces `docs/screenshots/panel-settings-{dark,light}.png` with it).
- `bash scripts/render_previews.sh` renders every screenshot in `docs/screenshots`.
- `--render-icons out.png` renders the icon sheet; `--render-menubar out.png` the menu bar item per mode. Neither reads a Hermes folder.

## Credits

Designed by Sarathi, Anubhav Ghosh's Hermes agent, and built and reviewed with Claude Code (Sonnet as builder, Opus as architect and reviewer).

Unofficial: not affiliated with Nous Research.

## License

MIT. See [LICENSE](LICENSE).
