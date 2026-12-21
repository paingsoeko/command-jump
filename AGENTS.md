# AGENTS.md

Guide for AI coding agents (Claude Code, Codex, Cursor, Copilot, Gemini, Aider and others) working on this repository. Human contributors can read it too.

## What this is

Command Jump is a native macOS menu bar app (SwiftUI, Swift 6) that moves the mouse pointer a little at a set interval so the Mac and chat apps stay "active". It pauses while the user is typing or moving the mouse, or while any camera or microphone is in use. User-facing behaviour is documented in [README.md](README.md); keep the two in sync.

- Platform: Apple Silicon, macOS 27+ (`-target arm64-apple-macos27.0`)
- No Xcode project, no Swift Package, no dependencies. One `swiftc` call in `build.sh`.
- No network access, no telemetry. Do not add any.

## Layout

| Path | Contents |
| --- | --- |
| `source/main.swift` | `MovementStyle`, `JumpController` (state, settings, run loop, movement), `HumanMotion` (random human-like paths), `AppDelegate`, `CommandJumpApp` (`Window` + `MenuBarExtra` scenes), `MenuBarPanel`, `SettingsView` |
| `source/InputMonitor.swift` | `PauseReason`, `InputMonitor`: idle time from CGEventSource, camera in use (CoreMediaIO), microphone in use (CoreAudio process objects) |
| `source/make-icon.swift` | Build-time tool that draws the app icon PNGs |
| `docs/screenshot.png`, `docs/menu-bar-panel.png` | README screenshots of the main window and the menu bar panel. Retake them when the UI changes |
| `build.sh` | Compiles, writes `Info.plist`, makes the icon, ad-hoc signs, verifies. `--package` zips to `dist/` |
| `.github/workflows/build.yml` | CI: builds on every push and PR; a `v*` tag publishes a GitHub release |

Build output (`*.app`, `.build/`, `dist/`) is git-ignored. Never commit it.

## Build and check

```bash
bash build.sh             # build + sign Command Jump.app
bash build.sh --package   # also dist/Command-Jump-<version>.zip + .sha256
```

`build.sh` passing (compile, `plutil -lint`, `codesign --verify --strict`) is the only automated check. There are no unit tests. Pointer movement needs Accessibility permission, so it can only be verified by a human running the app; say so instead of claiming it works.

## Conventions

- Swift 6 language mode with strict concurrency. UI and controller state are `@MainActor`; `JumpController` is `@Observable`.
- Use Swift concurrency (`Task`, `Task.sleep`, `ContinuousClock`) for timing, not `Timer`.
- Settings persist in `UserDefaults` from each property's `didSet`, and are clamped to their valid ranges on load. With `@Observable`, assigning a property inside its own `didSet` re-runs `didSet`; guard with `oldValue` comparisons as the existing code does.
- Keep the pointer at least 6 px inside the screen edges.
- Synthetic moves must not count as user input (see `lastSyntheticMove` in `InputMonitor.secondsSinceMouse`).
- Prefer small, focused changes in the existing files over new abstractions.

## Do not change without the maintainer's OK

- `CFBundleIdentifier` (`local.codex.mousemover`): changing it wipes users' saved settings and Accessibility grant.
- The minimum macOS version or the architecture.
- Quit behaviour: closing the window or ⌘Q only hides the app; only "Quit Command Jump" in the menu bar panel exits.
- Adding login items, network calls, analytics, or camera/microphone *recording* (only in-use checks are allowed, needing no permission).

## Releasing

1. Bump `VERSION` and `BUILD_NUMBER` at the top of `build.sh`, and the version in the README title.
2. Commit, then tag and push: `git tag v3.2 && git push origin v3.2`.
3. CI builds the zip and publishes the GitHub release.

## Commits and PRs

Short imperative subject line; explain *why* in the body. Run `bash build.sh` before opening a PR and update README.md when behaviour changes.
