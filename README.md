# Sarathi Pulse

A native macOS menu bar companion that shows what your Hermes Agent is doing right now.

## Features

- Live status dot in the menu bar, with a ripple while Hermes is working
- Spend today, with an optional daily budget, and a line "Today $5.60 · Fresh 268 · Out 61k · Cached 20M" (Fresh = new input tokens not served from cache, Out = tokens written, Cached = conversation history re-read from cache; hover for the explanation). When today's total is partial, an info glyph toggles an inline note under that line
- "Right now" card: what the agent is doing at the moment
- Helper agents that are running
- Coming up: scheduled cron jobs
- Health: cron watchers, locked chats, and the gateway with its uptime, plus a mouse-only gateway restart
- Spend sparkline
- Native Liquid Glass panel (macOS 26), light and dark appearance
- Accessibility: VoiceOver labels, Reduce Motion, Reduce Transparency, increased contrast
- Open at login

## Screenshots

![Panel, dark](docs/screenshots/panel-dark.png)
![Panel, light](docs/screenshots/panel-light.png)
![Menu bar icons](docs/screenshots/menubar-icons.png)
![Hermes not found](docs/screenshots/notfound.png)

## Privacy and safety

- Read-only towards Hermes. It never reads message text and has no network access.
- It reads: `state.db` (opened read-only) plus the optional files listed below.
- It writes exactly two things: its own spend history in `~/Library/Application Support/SarathiPulse` (`spend.json`, or `spend-<hash>.json` for a custom folder; files for folders unused for 30 days are removed), and its preferences. A temporary file is used for the restart command's error output.
- Restart rules: the gateway restart exists only for `~/.hermes`. It needs a real mouse click, a confirmation click, and has a 30 second cooldown. It is never available from the keyboard or VoiceOver; those users can run `hermes gateway restart` in a terminal. The `hermes` binary is looked up in a fixed list of locations (your saved `hermesPath` preference if it is a file named `hermes` outside any folder you chose, the default install, Homebrew, `/usr/local/bin`) and, last, with `command -v hermes` in a login shell (`zsh -lc`), which loads your shell profile. That lookup runs only for `~/.hermes`.
- The Hermes and Logs buttons never open anything from a folder you chose. Logs only reveals a plain folder in Finder; Hermes opens the desktop app found by its bundle identifier.

## Requirements

- macOS 14 or later. The glass material needs macOS 26; earlier systems get a blur material.
- A Swift 6 toolchain to build from source.

## Install

Download the zip from Releases, drag Sarathi Pulse to Applications, and on first launch right-click and choose Open. It is ad-hoc signed, not notarized.

Or build from source:

```
./build.sh
```

The app bundle is created at `build/Sarathi Pulse.app`.

## How it connects to Hermes

The Hermes folder is resolved in this order: `--root` (QA only), the folder saved in the settings, `HERMES_HOME`, then `~/.hermes`. A folder counts only if it contains `state.db`. If a saved folder disappears, it is cleared and the default is used, with a notice.

Files read (all but `state.db` are optional; a missing one hides its row):

- `state.db`: sessions and costs (read-only)
- `cron/jobs.json`: scheduled jobs
- `gateway.pid`: gateway process
- `processes.json`: background processes
- `logs/sarathi-graph.log`: optional memory counts ("Memory recalls N · Blocked N today"), shown only when present
- `notes/locked.json`: optional list of locked chats

Optional status files let an agent describe what it is doing. All text is reduced to one safe line and truncated.

`notes/pulse.json` (ignored when older than 2 hours; "fresh" within 15 minutes):

```json
{"now": "Drafting the weekly summary", "detail": "Collecting this week's notes",
 "started_at": 1789999700, "step": "3/7", "eta": "5m", "updated_at": 1789999940}
```

`now` is required (max 60 characters); `detail` max 80; `step` is `n/total`; `eta` max 20 characters.

`notes/pulse_auto.json` (fresh within 10 minutes):

```json
{"state": "tool", "label": "Searching files", "tool": "search_files", "since": 1789999800,
 "updated_at": 1789999990, "sessions": 2}
```

`state` and `updated_at` are required; `sessions` is clamped to 0 to 99.

## Configuration

Open Settings from the gear in the panel, or from the right-click menu on the menu bar item:

- Show spend in the menu bar
- Show daily budget (and its amount)
- Hermes folder (choose, reset)
- Open at login

## Known limitations

The `hermesPath` override and the login-shell `which hermes` lookup trust the current user's environment: anything running as you can set the former or alter your shell profile for the latter. Both results must still be an executable named `hermes` outside the chosen folder and `HERMES_HOME`.

## Architecture

`PulseCore` holds the pure logic (readers, state derivation, spend ledger, restart controller) and is covered by tests. `SarathiPulse` is the AppKit/SwiftUI shell. There are no third-party dependencies. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Development

```
swift test --disable-sandbox
./build.sh
```

For visual checks, the app can render the panel to a PNG using the fixtures, without touching a real Hermes folder:

```
.build/debug/SarathiPulse --render-preview out.png --root fixtures/hermes \
  [--appearance dark|light] [--backdrop light|dark|photo] [--now <epoch>]
```

`--render-preview` requires `--root`. See CONTRIBUTING.md.

## Credits

Designed by Sarathi, Anubhav Ghosh's Hermes agent, and built and reviewed with Claude Code (Sonnet as builder, Opus as architect and reviewer).

Unofficial: not affiliated with Nous Research.

## License

MIT. See LICENSE.
