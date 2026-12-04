# Sarathi Pulse

A native macOS menu bar companion that shows what your Hermes Agent is doing right now. It is read-only: it watches the files Hermes writes and never changes them.

## Features

- A status dot in the menu bar whose shape and colour show what Hermes is doing, with a ripple while it is busy
- Optional spend today next to the dot, with an optional daily budget
- A panel with: "Right now" (what the agent is doing), Helpers, Coming up (scheduled jobs), Health (gateway, background watchers, failed jobs, locked chats, memory recalls) and Spend (today, tokens, 7 day sparkline)
- A mouse-only gateway restart for the standard `~/.hermes` folder
- Native Liquid Glass panel on macOS 26 (blur material on earlier versions), light and dark appearance
- Accessibility: VoiceOver labels, keyboard navigation, Reduce Motion, Reduce Transparency, Increase Contrast
- Open at login

## Screenshots

![Panel, dark](docs/screenshots/panel-dark.png)
![Panel, light](docs/screenshots/panel-light.png)
![Menu bar icons](docs/screenshots/menubar-icons.png)
![Hermes not found](docs/screenshots/notfound.png)

The menu bar icon sheet is a QA render (`--render-icons`) of every shape in every colour, with the 8 ripple frames, on a dark and a light menu bar. It includes combinations the app never shows (see the table below: Problem is always red, and the other shapes are only ever green or amber).

## The menu bar status dot

### Shapes

| State | Shape | Ripple |
| --- | --- | --- |
| Idle | plain dot | no |
| Thinking | dot with a hollow centre | yes |
| Working | solid dot | yes |
| Building | dot with a small white square | yes |
| Problem | larger dot with a white "!" | no |

Active states (Thinking, Working, Building) show a ring that expands and fades out from the dot. With Reduce Motion, or with "Animate icon" turned off in Settings, the ripple does not move.

### Colours

| Colour | Meaning |
| --- | --- |
| Green | normal |
| Amber | attention: the daily budget is reached while "Show daily budget" is on, or the gateway restarted within the last 60 seconds. The shape still shows the state. |
| Red | Problem (always together with the "!" shape) |

When no Hermes folder is found, the dot is a plain green Idle dot and the panel shows a "Hermes not found" card.

### How the state is chosen

Each poll, the first matching rule wins:

1. **Problem**: the gateway is down, or a scheduled job failed (`last_status` is `error`) with its last run within the past 2 hours, or `state.db` failed to read on 3 polls in a row.
2. **Building**: a Claude Code process is running (see "What needs what").
3. **Working**: any of: a fresh `notes/pulse.json` (updated within 15 minutes); `notes/pulse_auto.json` fresh (within 10 minutes) with state `tool`; a live helper (sub-agent) session; a live chat session whose last activity is a tool; a scheduled job that started within the last 60 seconds; a running background process from `processes.json`.
4. **Thinking**: a live chat session (activity in `state.db` within the last 90 seconds), or a fresh `pulse_auto.json` with state `thinking`.
5. **Idle**: none of the above.

To avoid flicker, the shown state changes with a small delay when it calms down: moving to a busier state, or to Problem, is immediate; moving to a calmer state needs the new state on 2 polls in a row and at least 6 seconds.

Polling runs every 1.5 s while the panel is open, every 2 s while a session is live, and every 5 s otherwise.

## The panel

Left-click the dot to open the panel. Right-click (or Control-click) for a menu with Refresh now, Settings..., About Sarathi Pulse and Quit.

**Header.** The state word (Idle, Thinking, ...), the model used by the latest session ("No model yet" if none), and today's spend with the budget (" / $8") when "Show daily budget" is on. The amount turns amber at the budget and red at 125% of it. A small refresh glyph spins briefly when you refresh (R key or the menu).

**Right now.** One card, chosen in this order:

| Kind | Shown when | Card |
| --- | --- | --- |
| Pulse note | `notes/pulse.json` is fresh | its `now` text, `detail`, progress bar from `step`, "eta ...", elapsed since `started_at`. If `pulse_auto.json` is also active, its label appears as a small second line. |
| Auto pulse | `notes/pulse_auto.json` is fresh and not `idle` | its label ("Thinking..." for the thinking state), elapsed since `since`, "+N more" when it reports several sessions |
| Live session | a chat session was active in the last 90 s | "Using <tool>" or "Thinking...", plus "<source> session" |
| Claude Code build | a `claude` process is running | "Building <folder>", "Claude Code" |
| Scheduled job | a scheduled job started within 60 s | "Running <job>", "Scheduled job" |
| Helpers | only helper sessions are live | "N helpers working" |
| Stale pulse | `pulse.json` is between 15 minutes and 2 hours old | the note, dimmed, "Last update ..." |
| Idle | nothing else | "Nothing running. Quiet." and "Last active ..." from `state.db` |

Click the card (except Idle) for a details drawer: elapsed, started, step, ETA, source, activity and last update.

**Helpers.** Up to 6 rows, then "+N more": helper sessions (people icon, `source = subagent` in `state.db`, with the tool they are using), Claude Code builds (hammer icon, labelled by their working folder) and running background processes from `processes.json` (gear icon, at most 5). Each row shows its elapsed time; click for details. Hidden when empty.

**Coming up.** The next 3 enabled scheduled jobs from `cron/jobs.json` that are scheduled in the future, excluding "every ..." schedules, with a countdown. Shows "No schedule data" when `cron/jobs.json` is missing and "Schedule unreadable" when it cannot be parsed.

**Health.**
- Gateway: Up with its uptime, Down, or Unknown. Hover for when it started. The restart pill (circular arrow) sits on the right; see "Privacy and safety".
- Background watchers: "N background watchers · all OK" or "· N failing". Counts enabled jobs in `cron/jobs.json` whose schedule starts with "every". OK means the last run did not end with `error`.
- Each enabled job whose last run failed, in red, with "failed ... ago".
- "N chats locked", only when `notes/locked.json` exists.
- "Memory recalls N · Blocked N today", only when `logs/sarathi-graph.log` exists.
- A red dot next to the section title when the gateway is down or any job has failed.

**Spend.** A 7 day sparkline (with the budget line when shown) and the line "Today $5.60 · Fresh 268 · Out 61k · Cached 20M". Fresh = new input tokens not served from cache, Out = tokens written, Cached = conversation history re-read from cache. When today's total is partial (the app started mid-day, or was off across midnight), an info glyph appears; click it for "Counted since <time>, when the app started watching. Totals are complete from the next midnight."

**Footer.** Hermes (opens the Hermes desktop app), Logs (reveals `<Hermes folder>/logs` in Finder; greyed out if it is missing), Quit, and the gear for Settings.

Sections can be collapsed by clicking their titles; the choice is remembered.

**Keyboard** (while the panel is open): Tab / Shift-Tab and arrow keys move focus, Return or Space activates, R refreshes, Esc cancels a restart confirmation, closes a drawer or closes the panel, Command-, toggles Settings, Command-Q quits. The restart pill is never reachable from the keyboard.

## What needs what

Sarathi Pulse was written alongside one particular Hermes setup. Some rows rely on files that stock Hermes does not write. Each of these is optional: when the file is missing, its row is simply hidden or the app falls back to `state.db`.

| Feature | Works with stock Hermes? | Needs |
| --- | --- | --- |
| Status dot, live sessions, helpers, model name, spend | Yes | `state.db` |
| Coming up, background watchers, failed jobs | Yes | `cron/jobs.json` |
| Gateway row and uptime | Yes | `gateway.pid` (plain pid or JSON with `"kind": "hermes-gateway"`); optionally the hidden `gatewayPatterns` preference as a fallback |
| Background processes in Helpers | Yes | `processes.json` |
| "Right now" from a status note | No | `notes/pulse.json`, written by an agent, skill or script of your own. Without it, "Right now" uses session data from `state.db`. |
| "Right now" from automatic activity | No | `notes/pulse_auto.json`, written by a companion plugin or hook of your own |
| Memory recalls / blocked | No | `logs/sarathi-graph.log`, written by Sarathi's own memory-provider plugin ("sarathi-graph"). See below. Hidden if absent. |
| Locked chats | No | `notes/locked.json`, written by your own allowlist or blocking setup. Hidden if absent. |
| Claude Code builds | n/a | Any running `claude` process (the `claude` binary or the `@anthropic-ai/claude-code` package), not related to Hermes. Labelled by the process's working folder. |
| Gateway restart | Yes | The `hermes` CLI, found as described in "Privacy and safety". Only for `~/.hermes`. |
| Hermes button | Yes | The Hermes desktop app (bundle identifier `com.nousresearch.hermes`), or a source build at `~/.hermes/hermes-agent/apps/desktop/release/mac-arm64/Hermes.app` |
| Liquid Glass panel | n/a | macOS 26. macOS 14 and 15 get a blur material. |

### Status note formats

All text is reduced to one safe line and truncated.

`notes/pulse.json` (ignored when older than 2 hours; fresh within 15 minutes):

```json
{"now": "Drafting the weekly summary", "detail": "Collecting this week's notes",
 "started_at": 1789999700, "step": "3/7", "eta": "5m", "updated_at": 1789999940}
```

`now` is required (max 60 characters). `detail` max 80; `step` is `n/total` with `0 <= n <= total`; `eta` max 20 characters. `updated_at` falls back to the file's modification time. Dates may be epoch seconds or milliseconds, or ISO 8601 strings.

`notes/pulse_auto.json` (fresh within 10 minutes):

```json
{"state": "tool", "label": "Searching files", "tool": "search_files", "since": 1789999800,
 "updated_at": 1789999990, "sessions": 2}
```

`state` (`tool`, `thinking` or `idle`) and `updated_at` are required. `label` and `tool` are shown only if they are plain text (letters, spaces, colon, hyphen, up to 40 characters); otherwise `label` becomes "Working" and `tool` is dropped. `sessions` defaults to 1 and is clamped to 0 to 99; more than 1 shows "+N more".

`notes/locked.json`: a JSON array (one entry per locked chat) or object (one key per locked chat). Only the count is shown.

### Memory log format

`logs/sarathi-graph.log` is specific to Sarathi's own memory-provider plugin. Any other plugin can feed the same row by appending one JSON object per line:

```json
{"event": "recall", "ts": "2026-12-04T09:15:00Z"}
{"event": "recall_denied", "ts": 1796375700}
```

`event` must be `recall` or `recall_denied`; other events are ignored. The timestamp may be in `ts`, `time`, `timestamp` or `at` (epoch or ISO 8601); without one, the file's modification date is used. Only today's lines are counted. Lines over 64 KB are skipped, and only the last 1 MB is read when the app starts.

## Settings

Open Settings from the gear in the panel, Command-, in the panel, or Settings... in the right-click menu:

- Show daily budget, and the Daily budget amount ($1 to $500, default $8)
- Show spend in menu bar
- Animate icon (the ripple)
- Open at login (may ask for approval in System Settings > Login Items)
- Hermes folder: Choose... (must contain `state.db`) and Reset

Two preferences have no UI and can be set with `defaults write com.sarathi.pulse <key> ...`: `hermesPath` (path to the `hermes` binary used for restart) and `gatewayPatterns` (an array of strings that must all appear in a process command line for it to count as the gateway when `gateway.pid` does not identify it).

## How it connects to Hermes

The Hermes folder is resolved in this order: `--root` (QA only), the folder saved in Settings, `HERMES_HOME`, then `~/.hermes`. A folder counts only if it contains `state.db`. If a saved folder disappears, it is cleared and the default is used, with a notice.

Files read (all but `state.db` are optional):

- `state.db`: sessions and costs (opened read-only)
- `cron/jobs.json`: scheduled jobs
- `gateway.pid`: gateway process
- `processes.json`: background processes
- `notes/pulse.json`, `notes/pulse_auto.json`: optional status notes
- `notes/locked.json`: optional locked chats
- `logs/sarathi-graph.log`: optional memory counts

It also lists running processes (through libproc, without spawning `ps`) to check the gateway and find Claude Code.

## Privacy and safety

- Read-only towards Hermes. It never reads message text and has no network access. (The "About Hermes Agent" button on the not-found card opens the Hermes website in your browser.)
- It writes exactly two things: its own spend history in `~/Library/Application Support/SarathiPulse` (`spend.json`, or `spend-<hash>.json` for a custom folder; files for folders unused for 30 days are removed), and its preferences. A temporary file is used for the restart command's error output.
- Restart rules: the gateway restart exists only for `~/.hermes`. It needs a real mouse click, a confirmation click within 3 seconds, and has a 30 second cooldown. It is never available from the keyboard or VoiceOver; those users can run `hermes gateway restart` in a terminal. The `hermes` binary is looked up in a fixed list of locations (your saved `hermesPath` preference if it is a file named `hermes` outside any folder you chose, the default install `~/.hermes/hermes-agent/.hermes/bin/hermes`, `/opt/homebrew/bin/hermes`, `/usr/local/bin/hermes`) and, last, with `command -v hermes` in a login shell (`zsh -lc`), which loads your shell profile. That lookup runs only for `~/.hermes`.
- The Hermes and Logs buttons never open anything from a folder you chose. Logs only reveals a plain folder in Finder; Hermes opens the desktop app found by its bundle identifier.

## Troubleshooting

- **"Hermes not found".** No folder with `state.db` was found. Use "Choose Hermes folder..." on the card, or set `HERMES_HOME`, or install Hermes Agent into `~/.hermes`.
- **A row is missing.** Rows backed by optional files are hidden when the file is absent: locked chats (`notes/locked.json`), memory recalls (`logs/sarathi-graph.log`), Helpers when nothing is running, Coming up when no future non-"every" job exists. See "What needs what".
- **No restart pill.** The pill is shown only when the active folder is exactly `~/.hermes`, not for a custom folder or a different `HERMES_HOME`. If it shows "hermes not found", the CLI was not found in the locations listed above; set `hermesPath` or use "Copy command" and run it in a terminal.
- **Spend shows an info glyph or seems low.** Today's total only counts spend observed since the app started watching (or since it was off across midnight). It is complete from the next midnight. Claude Code builds are not included.

## Requirements

- macOS 14 or later. The glass material needs macOS 26; earlier systems get a blur material.
- A Swift 6 toolchain to build from source.

## Install

Download the zip from Releases, drag Sarathi Pulse to Applications, and on first launch right-click and choose Open. It is ad-hoc signed, not notarized. The current version is 1.0.0.

Or build from source (Apple silicon):

```
./build.sh
```

This builds a release binary for arm64 and creates `build/Sarathi Pulse.app` (version 1.0.0, build 1 unless `VERSION` / `BUILD` are set in the environment), ad-hoc signed.

## Known limitations

- The `hermesPath` override and the login-shell `command -v hermes` lookup trust the current user's environment: anything running as you can set the former or alter your shell profile for the latter. Both results must still be an executable named `hermes` outside the chosen folder and `HERMES_HOME`.
- `build.sh` builds for Apple silicon (arm64) only.

## Architecture

`PulseCore` holds the pure logic (readers, state derivation, spend ledger, restart controller) and is covered by tests. `SarathiPulse` is the AppKit/SwiftUI shell. There are no third-party dependencies. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Development

```
swift build
swift test --disable-sandbox
./build.sh
```

For visual checks, the app can render the panel to a PNG using the fixtures, without touching a real Hermes folder:

```
.build/debug/SarathiPulse --render-preview out.png --root fixtures/hermes \
  [--appearance dark|light] [--backdrop light|dark|photo] [--now <epoch>]
```

`--render-preview` requires `--root`. `.build/debug/SarathiPulse --render-icons out.png` renders the menu bar icon sheet. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

Designed by Sarathi, Anubhav Ghosh's Hermes agent, and built and reviewed with Claude Code (Sonnet as builder, Opus as architect and reviewer).

Unofficial: not affiliated with Nous Research.

## License

MIT. See LICENSE.
