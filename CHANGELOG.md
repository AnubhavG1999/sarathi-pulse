# Changelog

## 1.2.1

Status fixes. Still zero model tokens and no network access.

- A `notes/pulse.json` with an empty or whitespace-only `now` is ignored, as if the file were missing. It no longer shows Working with a blank card, or a blank dimmed "Last update" card for two hours.
- `notes/pulse.json` and `notes/pulse_auto.json` with `updated_at` more than 2 minutes in the future are ignored, instead of counting as fresh. The same applies to a session's last activity in `state.db`.
- Background processes from `processes.json` count as Working even when the command is a shell script (`bash build.sh`, `sh -c ...`); they are listed in Helpers as "script".
- A background process whose entry says it exited (`exited`, `exit_code`, `finished_at`), or whose pid now belongs to a different process, no longer counts as running.
- The Helpers list caps background processes at 5 after filtering, not before.
- README: `now` must be non-empty; delete the file to clear a note; `sessions: 0` with state `tool` documented.

## 1.2.0

Chart and Settings polish. Still zero model tokens and no network access.

- Plan usage chart: a y axis (faint gridlines every 25%, 0/50/100% labels in a right gutter), weekday labels for the weekly window and hour ticks for a 5 hour window (locale and time zone aware), a gradient line over a fuller area, and a "now" dot with a halo and a value label such as "42%". The label turns amber above pace or at 80% (100% is amber, never red), and the dot itself turns amber at 80%. It still draws in only when the panel opens, and Reduce Motion shows the final state.
- VoiceOver reads the chart as the used percentage, the elapsed share of the window, above, on or below pace, and the reset time.
- The 7 day spend sparkline gets the same faint gridlines, with the week's highest day and $0 on the right.
- Settings now look like the rest of the panel: a section with icon rows, hairline dividers, compact switches in the accent colour and a - / + budget stepper instead of the default controls. It slides open like the other sections (a fade with Reduce Motion).
- Every Settings row is keyboard reachable in top to bottom order after the footer buttons, with the usual hover, press and focus ring.

## 1.1.0

Billing-mode awareness, from an optional `notes/pulse_billing.json`. Without that file nothing changes.

- Plan mode (Claude subscription): the most-used window's percentage in the menu bar and header, and a Plan usage section with a bar and reset time per window and a weekly pace chart (once there are two readings).
- "API value today": what today's subscription turns would cost at API list prices. Notional, not money spent.
- API-key fallback: amber dot, "On API key · plan limit until ...", and spend and the daily budget limited to the API key.
- Amber at 80% of a plan window (fixed); 100% is amber, never red.
- Spend history v3: spend split by billing mode, plus hourly plan usage for 8 days. Older files upgrade automatically, with every earlier day counted as API-key spend.
- If the billing file goes stale on the subscription, new spend stays in the plan bucket for one more hour.
- Reference writer `scripts/pulse_billing.py` (a no-agent Hermes cron script) with tests, run in CI.
- The panel's header and footer stay pinned when the panel is taller than the screen; only the middle scrolls.
- "Show spend in menu bar" is titled "Show spend or plan usage in menu bar" once a billing file has named a mode.
- VoiceOver: the header's plan percentage reads as one label; the collapsed Plan usage section says "On API key" during a fallback.
- README: new Cost section.

## 1.0.0

First public release.

- Menu bar status dot: Idle, Thinking, Working, Building and Problem shapes; green, amber (budget reached or gateway just restarted) and red; a ripple while busy.
- Optional spend today in the menu bar, with an optional daily budget.
- Panel: Right now, Helpers, Coming up, Health (gateway uptime, background watchers, failed jobs, locked chats, memory recalls) and Spend (today, Fresh/Out/Cached tokens, 7 day sparkline, partial-day note).
- Mouse-only gateway restart with confirmation and cooldown, for `~/.hermes` only.
- Hermes folder selection (Settings, `HERMES_HOME`, `~/.hermes`), open at login.
- Optional status notes (`notes/pulse.json`, `notes/pulse_auto.json`) and optional rows for locked chats and memory-plugin logs.
- Liquid Glass panel on macOS 26, blur on macOS 14 and 15; light and dark; VoiceOver, keyboard navigation, Reduce Motion, Reduce Transparency, Increase Contrast.
- Read-only towards Hermes, no network access, no third-party dependencies.
