# Changelog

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
