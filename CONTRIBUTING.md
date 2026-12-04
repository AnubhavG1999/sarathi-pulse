# Contributing

Thanks for helping. Keep changes small and focused: one idea per pull request.

## Project layout

- `Sources/PulseCore/`: pure logic (readers, state derivation, spend ledger, restart controller, panel placement, keyboard and launch safety). No AppKit or SwiftUI.
- `Sources/SarathiPulse/`: the app shell (status item, panel, SwiftUI views).
- `Tests/PulseCoreTests/`: tests for `PulseCore` (Swift Testing).
- `fixtures/hermes/`: a fake Hermes folder for tests and previews; `fixtures/variants/`: odd inputs. `scripts/make_fixtures.py` regenerates them.
- `scripts/render-icon.swift`: draws the app icon (used by `build.sh`).
- `docs/`: architecture notes and screenshots.

## Build, test, preview

```
swift build
swift test --disable-sandbox
./build.sh                      # release app at build/Sarathi Pulse.app
.build/debug/SarathiPulse --render-preview out.png --root fixtures/hermes [--appearance light]
.build/debug/SarathiPulse --render-icons icons.png
```

CI runs `swift build` and `swift test --disable-sandbox`. `./build.sh` must also succeed.

## Rules

- Keep `PulseCore` pure: no AppKit or SwiftUI, no UI state. Logic goes there, with tests; the `SarathiPulse` target is only the shell.
- No network access and no third-party dependencies.
- Respect the privacy rules: the app is read-only towards Hermes, never reads message text, and writes only its own spend history and preferences. Nothing that launches a program may depend on a folder the user chose.
- Use the fixtures in `fixtures/hermes` for visual checks (`--root`). Never point tests or previews at your real `~/.hermes`, and never run the real `hermes` binary from tests.
