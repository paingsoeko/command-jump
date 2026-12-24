# AGENTS.md

Guide for AI coding agents (Claude Code, Codex, Cursor, Copilot, Gemini, Aider and others) working on this repository. Human contributors can read it too.

## What this is

Command Jump is a native macOS menu bar app (SwiftUI, Swift 6) that keeps the Mac awake. A session runs one or both modes: **Keep Awake** (default; IOKit power assertions) and **Move Pointer** (optional; moves the pointer a little at a set interval, waiting while the user types or moves the mouse, or while any camera or microphone is in use). Sessions can be paused, have an optional run timer, and are recorded in a local history. User-facing behaviour is documented in [README.md](README.md); keep the two in sync.

- Platform: Apple Silicon, macOS 27+ (`-target arm64-apple-macos27.0`)
- No dependencies. Today: no Xcode project, one `swiftc` call in `build.sh` over every file in `source/` (except `source/Resources/`).
- Approved direction: a modular monolith in a native Xcode project, using the same `source/` folders (file-system synchronized groups), with extra targets only where the platform requires them (WidgetKit/Control Center extension, watchOS app, tests). Not created yet: this machine has only the Command Line Tools, and the project must be built and verified before it lands. Keep `build.sh` working until then.
- No network access, no telemetry. Do not add any.

## Layout

| Path | Contents |
| --- | --- |
| `source/App/` | `CommandJumpApp` (`Window`, `Settings`, `MenuBarExtra` scenes; registers the controller for App Intents), `AppDelegate` (quit behaviour, Dock icon, release on terminate) |
| `source/Core/` | `SessionController` (single source of truth: state, modes, run timer, loop), `SessionSettings` (UserDefaults), `SessionModels` |
| `source/Services/` | `PowerManagementService` (IOPM assertions), `MovementService` + `HumanMotion` (pointer paths), `ActivityDetectionService` + `InputMonitor` (idle time, camera, microphone), `PermissionService` (Accessibility), `LoginItemService` (`SMAppService`) |
| `source/Features/` | `Session/` (main window, shared status/controls views), `MenuBar/`, `Preferences/` (Settings panes), `History/` (store + views) |
| `source/Integrations/` | App Intents and App Shortcuts |
| `source/Shared/` | Formatting helpers |
| `source/Resources/make-icon.swift` | Build-time tool that draws the app icon PNGs (not compiled into the app) |
| `tests/` | Swift Testing unit tests and fakes; compiled with the app sources minus `App/CommandJumpApp.swift` |
| `docs/screenshot.png`, `docs/menu-bar-panel.png`, `docs/settings.png` | README screenshots. Retake them when the UI changes |
| `docs/modernization-audit.md` | 4.0 audit, API matrix, blockers, P0–P2 checklist |
| `build.sh` | Compiles, writes `Info.plist`, makes the icon, ad-hoc signs, verifies. `--test` runs the unit tests, `--package` zips to `dist/` |
| `.github/workflows/build.yml` | CI: builds and tests on every push and PR; a `v*` tag publishes a GitHub release |

Build output (`*.app`, `.build/`, `dist/`) is git-ignored. Never commit it.

## Build and check

```bash
bash build.sh             # build + sign Command Jump.app
bash build.sh --test      # build and run the unit tests (Swift Testing)
bash build.sh --package   # also dist/Command-Jump-<version>.zip + .sha256
```

Automated checks: `build.sh` (compile, `plutil -lint`, `codesign --verify --strict`) and `build.sh --test`. Tests drive `SessionController` through fakes (`tests/Fakes.swift`) and a manual clock; add a test with every change to session, settings or history logic. Pointer movement needs Accessibility permission and power assertions need a real session, so they can only be fully verified by a human running the app (`pmset -g assertions` shows the assertions); say so instead of claiming they work.

## Conventions

- Swift 6 language mode with strict concurrency. UI, controller and services are `@MainActor`; `SessionController`, `SessionSettings` and `SessionHistoryStore` are `@Observable`.
- One `SessionController` owns all session state. Views, the menu bar and App Intents only call its commands; no business logic in views, no second store.
- Services are injected into `SessionController.init` behind small protocols (`PowerAsserting`, `PointerMoving`, `ActivityDetecting`, `PermissionChecking`, `SessionClock`) so tests can fake them. Don't add protocols that no test needs.
- No timers while idle: the session loop runs only while a session needs it (1 s with Move Pointer; once a minute for a run timer; not at all for Keep Awake alone). Countdowns use `Text(timerInterval:)`.
- `@State` is a macro in the macOS 27 SDK whose plugin ships only with Xcode. Until the Xcode project exists, use `private let x = State(initialValue: …)` with `.wrappedValue` / `.projectedValue`.
- Don't call `UserDefaults.register(defaults:)`: its registration domain is shared across the process and hides whether a key was really saved. Read with an explicit fallback as `SessionSettings.load()` does.
- Respect Reduce Motion (`motionSafeAnimation`), Reduce Transparency and Increase Contrast; use semantic colors and SF Symbols; give icon-only controls an accessibility label.
- Use Swift concurrency (`Task`, `Task.sleep`, `ContinuousClock`) for timing, not `Timer`.
- Settings persist in `UserDefaults` from each property's `didSet`, and are clamped to their valid ranges on load. Keep the 3.x keys (`movementInterval`, `movementStyle`, …) so upgrades keep their settings. With `@Observable`, assigning a property inside its own `didSet` re-runs `didSet`; guard with `oldValue` comparisons as the existing code does.
- Keep the pointer at least 6 px inside the screen edges.
- Synthetic moves must not count as user input (see `lastSyntheticMove` in `InputMonitor.secondsSinceMouse`).
- Prefer small, focused changes in the existing files over new abstractions.

## Do not change without the maintainer's OK

- `CFBundleIdentifier` (`local.codex.mousemover`): changing it wipes users' saved settings and Accessibility grant.
- The minimum macOS version or the architecture.
- Quit behaviour: closing the window or ⌘Q only hides the app; only "Quit Command Jump" in the menu bar panel exits.
- Adding network calls (including a listener for a Watch companion), analytics, or camera/microphone *recording* (only in-use checks are allowed, needing no permission).
- Launch at login is approved only as it is: `SMAppService.mainApp`, off by default, user-controlled in Settings › General. No helper apps or launch agents.
- Adding features meant to make the user look present in other apps. Move Pointer stays an optional, secondary mode.

## Releasing

1. Bump `VERSION` and `BUILD_NUMBER` at the top of `build.sh`, and the version in the README title.
2. Commit, then tag and push: `git tag v4.1 && git push origin v4.1`.
3. CI builds the zip and publishes the GitHub release.

## Commits and PRs

Short imperative subject line; explain *why* in the body. Run `bash build.sh` and `bash build.sh --test` before opening a PR and update README.md when behaviour changes.
