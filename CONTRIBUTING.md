# Contributing

Thanks for helping. Keep changes small and focused: one idea per pull request.

- Run the tests before opening a PR: `swift test --disable-sandbox`. `./build.sh` must also succeed.
- Keep `PulseCore` pure: no AppKit or SwiftUI, no UI state. Logic goes there, with tests; the `SarathiPulse` target is only the shell.
- No network access and no third-party dependencies.
- Respect the privacy rules: the app is read-only towards Hermes, never reads message text, and writes only its own spend history and preferences. Nothing that launches a program may depend on a folder the user chose.
- Use the fixtures in `fixtures/hermes` for visual checks (`--root`). Never point tests or previews at your real `~/.hermes`, and never run the real `hermes` binary from tests.
