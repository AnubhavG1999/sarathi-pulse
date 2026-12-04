# Architecture

## Modules

- **PulseCore** (library, no UI): readers for the Hermes files, the snapshot loader, state derivation, spend ledger, restart controller, formatting and sanitising. Covered by `Tests/PulseCoreTests`.
- **SarathiPulse** (executable): the AppKit/SwiftUI shell. `StatusController` owns the status item and panel, `PulseModel` owns polling and preferences, `Views/` holds the SwiftUI panel.
- No third-party dependencies; SQLite3 comes from the system.

## Data flow

loader -> snapshot -> model -> views.

`SnapshotLoader` (an actor) reads `state.db` (read-only), `cron/jobs.json`, `processes.json`, `gateway.pid`, the optional status notes and logs, and a throttled `ps` scan. It returns a `Snapshot`; `StateDeriver` turns it into the state shown (idle, working, problem and so on). `PulseModel` polls (1.5 s with the panel open, 2 s with a live session, otherwise 5 s), applies hysteresis to the state and publishes the snapshot. The views render from the model. An unchanged snapshot is not republished while the panel is closed.

## Status item and custom panel

The app owns an `NSStatusItem` and a borderless panel instead of using `MenuBarExtra`. It needs exact placement under the item, a right-click menu, a glass material with a blur fallback, closing on an outside click, and a restart button that accepts only a real mouse click. `MenuBarExtra` gives no control over those.

## CPU lessons

- No per-frame animation: the icon animates on a slow timer, only while something is active, and respects Reduce Motion.
- No cursor changes (they cause extra redraws and wake-ups).
- No live blur over changing content; the material is applied once to the panel.
- Cost is per animation frame (each frame re-lays-out the hosting window and re-composites the glass), so animate fewer frames, not fewer views. Measured: rollers off 1.7% CPU, 0.22 s rollers 8.5% (debug) / 13-18% (release), panel closed ~0.4%.
- Number rollers (`RollingText`) use a 0.14 s animation, roll only for 90 s after the panel opens (`RollPolicy`, `PanelUIState.openedAt`), then update plainly with animations disabled. Reopening re-enables them. Only per-second timers and minute-granular countdowns use them; the 1 s `TimelineView` exists only while the panel is open.
- Debug builds: `SARATHI_ROLL=none|all` (default `all`, read once at startup) turns rollers off for CPU A/B tests without rebuilding.
- Round 19 (root cause): per-second values must never animate. A/B on identical active data, release build, panel open: active card 8.0%; `SARATHI_NORIPPLE=1` 8.0% (no effect); `SARATHI_NOROLL=1` 1.6%; `SARATHI_NOTICK=1` 1.1%; idle data 1.2%. Every per-second change (live elapsed timers) rolled once a second and each animation frame re-rendered the whole panel. Elapsed text is now split (`Fmt.elapsedParts`, `ElapsedText`): the hours/minutes piece rolls (changes once a minute), the seconds piece is plain text with animations disabled. Lesson: animate rarely changing values only; per-frame cost is whole-panel.
- Round 20: SwiftUI animation = whole-panel frame cost; use Core Animation for per-second effects. The seconds digits are an `OdometerText` (NSViewRepresentable, clipped per-digit CALayers, one 0.22 s ease-out CABasicAnimation pair per changed digit, run by the render server; no timers, no per-frame main-thread work). Instant swap with Reduce Motion, panel closed, or when the digit count changes; `SARATHI_NOODOMETER=1` restores the round-19 plain Text.
- Debug env switches (`FX.swift`): `SARATHI_NOODOMETER`, `SARATHI_NOHELP`, `SARATHI_NOHOVER`, `SARATHI_NOONHOVER`, `SARATHI_NOGLASS`, `SARATHI_NORESIZEANIM`, `SARATHI_NOROLL`, `SARATHI_NORIPPLE`, `SARATHI_NOTICK` (all `=1`), and `SARATHI_ROLL=none|all`. Not the cause (tested): ripple, hover effects, `.help` tooltips, onHover tracking, animated resize, NSGlassEffectView, pointer position.
- File reads are gated by file stamp, `ps` is throttled, and unchanged data is not assigned.

## Privacy model

Hermes files are only read; `state.db` is opened read-only. Message text is never read. There is no network access. The app writes only its preferences and its spend history under `~/Library/Application Support/SarathiPulse`. Restart is possible only for exactly `~/.hermes`, from a mouse click with a confirm step and a 30 s cooldown. The Hermes and Logs buttons never open anything from a user-chosen folder.
