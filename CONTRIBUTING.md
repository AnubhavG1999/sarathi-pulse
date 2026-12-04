# Contributing

Keep changes small: one idea per pull request.

## Layout

| Path | Contents |
| --- | --- |
| `Sources/PulseCore/` | pure logic: readers, state, billing, spend ledger, restart controller, placement, keyboard and launch safety. No AppKit or SwiftUI. |
| `Sources/SarathiPulse/` | the app shell: status item, panel, SwiftUI views |
| `Tests/PulseCoreTests/` | Swift Testing tests for `PulseCore` |
| `fixtures/` | fake Hermes folders (`hermes`, `hermes-plan`, `hermes-fallback`) and odd inputs (`variants/`); regenerate with `scripts/make_fixtures.py` |
| `scripts/pulse_billing.py` | the reference billing writer, with `test_pulse_billing.py` |
| `scripts/render_previews.sh` | renders the screenshots in `docs/screenshots` |
| `scripts/render-icon.swift` | draws the app icon (used by `build.sh`) |

## Build and test

```
swift build
swift test --disable-sandbox
./build.sh
python3 -m unittest scripts/test_pulse_billing.py
```

CI runs all but `./build.sh`, which must also succeed. Preview commands are in the README under Development.

## Rules

- `PulseCore` stays pure (no AppKit, SwiftUI or UI state). Logic goes there, with tests.
- No network access and no third-party dependencies in the app.
- The app is read-only towards Hermes, never reads message text, and writes only its spend history and preferences. Nothing that launches a program may depend on a folder the user chose.
- Use the fixtures for visual checks (`--root`). Never point tests or previews at a real `~/.hermes`, and never run the real `hermes` binary or import Hermes from tests.
- Docs: plain and short, no em dashes, no emojis.
