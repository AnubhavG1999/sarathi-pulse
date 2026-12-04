# Architecture

## Modules

- **PulseCore** (library, no UI): readers for the Hermes files, the snapshot loader, state derivation, billing, spend ledger, restart controller, formatting and sanitising, and the pure parts of the shell (panel placement, keyboard policy, folder and launch checks). Tested in `Tests/PulseCoreTests`.
- **SarathiPulse** (executable): the AppKit/SwiftUI shell. `StatusController` owns the status item and panel, `PulseModel` owns polling and preferences, `Views/` holds the panel.
- No third-party dependencies; SQLite3 comes from the system.
- `scripts/pulse_billing.py`: the reference writer for `notes/pulse_billing.json`. It runs inside Hermes as a no-agent cron job and is the only part that touches Hermes credentials; the app only reads its output.

## Data flow

`SnapshotLoader` (an actor) reads `state.db` (read-only), `cron/jobs.json`, `processes.json`, `gateway.pid`, the optional notes and logs, and a throttled process list, and returns a `Snapshot`. `StateDeriver` turns it into the shown state. `PulseModel` polls (`PollPolicy`: 1.5 s with the panel open, 2 s with a live session, otherwise 5 s), applies hysteresis and publishes. Views render from the model. An unchanged snapshot is not republished while the panel is closed.

## Billing (`Billing.swift`)

- `readBilling` parses `notes/pulse_billing.json` (max 64 KB, 6 windows, sanitised labels). The loader stat-gates it: one stat per poll while unchanged.
- `BillingDeriver.display` gives `.dollars` (no, stale or unknown file: the 1.0.0 UI), `.plan(PlanView)` or `.apiKey(fallback:)`. The display drives the menu bar text (`MenuBarText`), the dot tone (`MenuBarStatus`), the budget figure and which panel sections show.
- `BillingDeriver.attributionMode` picks the ledger bucket for new spend: the displayed mode, except that a subscription file stale for under an hour keeps the plan bucket.
- The age text of dimmed windows is ignored when comparing snapshots, so it never republishes on its own.

## Spend ledger v3 (`SpendLedger.swift`)

- `modeDays` splits each day's dollars into API-key and plan buckets by the mode at observation time.
- `planHours` keeps one hourly maximum per window id: 8 days, at most 200 samples per window and 8 ids. A sample is recorded only when the writer's `fetched_at` moves.
- Older files decode leniently and upgrade with every day in the API bucket (`modeDays[k] = [days[k], 0]`), which is how 1.0.0 counted them.

## Plan chart

`PlanChart` (pure) picks the window (the week if it has a period and reset time, else the most-used window), builds the series from `planHours` plus the live reading, and computes the pace diagonal. The y axis is fixed at 0 to 100%. The live point sits at `usage.fetched_at`, not at now, and the ledger bucket for that fetch's hour is dropped so one fetch never counts twice. The pace input uses the clock floored to the minute. `PlanChart.isDrawable` hides the chart below two points. The view is `PlanLineChart`. Its axes and callout come from `ChartAxis` (pure, in PulseCore): `percentTicks` (25% gridlines, labels thinned to fit), `timeAxis` (local midnights with one weekday label per full day for a week, whole-hour ticks for shorter windows), `fitLabels` / `clampCenter` (labels never clip or overlap) and `calloutCenter` (value label above the dot, below it near 100%). `PaceStatus` compares the latest reading with pace at that reading's time and tints the callout. Settings rows use `SettingsLogic` (budget stepping, control ids); `KeyboardPolicy.focusOrder` always puts `settings.*` ids last, in layout order.

## Status item and custom panel

The app owns an `NSStatusItem` and a borderless panel instead of `MenuBarExtra`, which gives no control over exact placement, a right-click menu, a glass material with a blur fallback, closing on an outside click, or a restart button that accepts only a real mouse click.

Panel height: header and footer are pinned and only the middle scrolls. The total is capped at `PanelSizing.maxHeight` (560 pt, never more than the screen's visible height minus margins). Offscreen previews render the whole panel unscrolled.

## CPU

Measured, release build, panel open on identical active data: active card 8.0% before the fixes below; rollers off 1.6%; 1 s tick off 1.1%; idle data 1.2%. Panel closed about 0.4%. The ripple, hover effects, `.help` tooltips, onHover tracking, animated resize, NSGlassEffectView and pointer position were tested and ruled out.

Lessons:

- Cost is per animation frame: each frame re-lays-out the hosting window and re-composites the glass. Animate fewer frames, not fewer views.
- Per-second values must not use SwiftUI animation. Elapsed text is split (`Fmt.elapsedParts`, `ElapsedText`): hours and minutes may roll; seconds are an `OdometerText` (per-digit CALayers, one 0.22 s Core Animation pair per changed digit, run by the render server). It swaps instantly with Reduce Motion, with the panel closed, or when the digit count changes. Offscreen previews use plain text.
- Number rollers (`RollingText`, 0.14 s) roll only for 90 s after the panel opens (`RollPolicy`), then update plainly. The 1 s `TimelineView` exists only while the panel is open.
- The menu bar ripple is one Core Animation layer (8 frame, 6 fps fallback), only while active, and respects Reduce Motion.
- No cursor changes and no live blur over changing content.
- File reads are stamp-gated, the process list is throttled, unchanged data is not assigned.
- The plan chart has no timeline: its data moves only when the writer fetches, and it draws in only on panel entrance.

## Diagnostic switches

Read once at startup; they only turn effects off.

- All builds (`FX.swift`): `SARATHI_NOHELP`, `SARATHI_NOHOVER`, `SARATHI_NOONHOVER`, `SARATHI_NOGLASS`, `SARATHI_NOROLL`, `SARATHI_NORIPPLE`, `SARATHI_NOTICK`, `SARATHI_NORESIZEANIM`, `SARATHI_NOODOMETER` (all `=1`); `SARATHI_DUMP_WINDOW=1` or `--dump-window` (window report to stderr when the panel opens); `SARATHI_PS_FALLBACK=1` (`/bin/ps` instead of libproc).
- Debug builds only: `SARATHI_ROLL=none|all` (default `all`).

QA flags: `--root <dir>` (fixture folder; restart becomes a dry run), `--open-panel` (with `--root`), `--render-preview <png>` (with `--appearance`, `--backdrop`, `--now`, `--seed-history <json>`), `--render-icons <png>`, `--render-menubar <png>` (status item per billing mode, drawn with the live item's `StatusTitle`, `MenuBarText` and `MenuBarStatus`; reads no files).

## Privacy model

Hermes files are only read; `state.db` is opened read-only; message text is never read; there is no network access. The app writes only its preferences and its spend history (numbers only). It never reads credentials: the billing writer does, on the Hermes side. Restart works only for exactly `~/.hermes`, from a mouse click, with a confirm step and a 30 s cooldown. The Hermes and Logs buttons never open anything from a user-chosen folder.
