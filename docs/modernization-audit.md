# Command Jump modernization: audit (2026-12-21)

Scope: the "Native macOS Modernization" brief (P0–P2). Sections 1–4 are the audit as found in 3.1; sections 5–8 record the decisions, what 4.0 implements, measurements and the checklist.

## 1. Existing architecture (3.1)

| Area | Today |
| --- | --- |
| Size | 3 Swift files, ~1,000 lines. `main.swift` (839) holds model, controller, motion, app, all views. |
| Build | One `swiftc` call in `build.sh`, ad-hoc signed, no Xcode project, no SwiftPM, no dependencies. CI runs the same script on `macos-latest`. |
| State | One `@MainActor @Observable JumpController`, shared by the `Window` and the `MenuBarExtra` through `.environment`. Already a single source of truth. |
| Timing | One `Task` loop, 1 s tick, only while running. Idle app has no timers. A second `Task` runs a glide. |
| Persistence | `UserDefaults` from each property's `didSet`, clamped on load. Keys: `movementInterval`, `movementStyle`, `movementRange`, `resumeDelay`, `pauseForCamera`, `pauseForMicrophone`, `runLimitMinutes`. |
| Power | `ProcessInfo.beginActivity([.idleSystemSleepDisabled, .idleDisplaySleepDisabled])` tied to Start/Stop. Not separable from movement. |
| Activity detection | `CGEventSource` idle times; camera via CoreMediaIO `DeviceIsRunningSomewhere`; mic via CoreAudio process objects. Polled once a second while running, off the main actor (`@concurrent`). |
| Lifecycle | Stops on sleep, session resign, screen lock. Quit only from the menu bar panel; ⌘Q/close hide. Dock icon only while the window is open (`.accessory` otherwise). |
| Permissions | Accessibility (prompt on Start, re-checked every tick). Camera/mic checks need none. |
| UI | Grouped `Form`, already uses `.glass`/`.glassProminent` buttons, one `GlassEffectContainer`, SF Symbol `replace`/`bounce`, `numericText` transitions. Menu bar panel is a 360×600 scrolling copy of the window. |
| States | Running / Paused (automatic: input, camera, mic) / Stopped. No user-initiated Pause. |
| Tests | None. `build.sh` (compile, `plutil -lint`, `codesign --verify`) is the only check. |

Already met by the existing code: native `MenuBarExtra`, shared state between window and menu bar, no Dock icon when hidden, Light/Dark via semantic colors, event-driven idle (no timers when stopped), lifecycle stop on sleep/lock.

## 2. Toolchain on this Mac

- Command Line Tools only (no Xcode). Swift 6.4, macOS SDK 27.0, host macOS 27.2.
- `xcodebuild`, `actool`, and the App Intents metadata processor are **not installed**.
- No watchOS SDK.
- `swift test` (SwiftPM + Swift Testing) failed with a frontend fatal error in this CLT install. A `swiftc`-built Swift Testing runner works (`build.sh --test`).
- Found during implementation: in the macOS 27 SDK `@State` is a macro whose plugin (`SwiftUIMacros`) ships only with Xcode. Code built with `swiftc` uses the `State` struct directly.

## 3. SDK / API compatibility matrix

| Feature | API | In SDK 27.0 | Buildable here (CLT + `swiftc`) | Notes |
| --- | --- | --- | --- | --- |
| Liquid Glass | `glassEffect`, `GlassEffectContainer`, `.glass` styles | Yes | Yes | Already partly used. |
| Menu bar | `MenuBarExtra(.window)` | Yes | Yes | Exists. |
| Keep Awake | `IOPMAssertionCreateWithName` (IOKit) | Yes | Yes | Separate system-sleep and display-sleep assertions. |
| Accessibility prefs | `accessibilityReduceMotion/Transparency`, `colorSchemeContrast` | Yes | Yes | |
| SF Symbol effects | `symbolEffect`, `contentTransition(.symbolEffect)` | Yes | Yes | Exists. |
| Launch at login | `SMAppService.mainApp` | Yes | Yes | **Needs maintainer OK** (AGENTS.md: no login items). |
| App Intents / App Shortcuts | `AppIntent`, `AppShortcutsProvider` | Yes | Compiles, **not discoverable** | Shortcuts/Spotlight read `Metadata.appintents`, produced by Xcode's metadata processor. Without Xcode the intents exist in code but the system never lists them. |
| Widgets | WidgetKit `.appex` | Yes | **No (practically)** | Needs an extension bundle, an App Group for shared state (requires a Team ID signature, not ad-hoc), and Xcode to produce it reliably. |
| Control Center controls | `ControlWidget` (WidgetKit, macOS 26+) | Yes | **No** | Official API exists, same extension + App Group requirements as widgets. |
| Live Activities | ActivityKit `Activity`, WidgetKit `ActivityConfiguration`, AppIntents `LiveActivityIntent` | **SDK 27.3: yes** (macOS 27.3+; only the old `contentState:` APIs are Mac-unavailable). SDK 27.0: no | Main-app side type-checks with CLT 27.3 (authorization, `activities`, request, update, end, `LiveActivityIntent`). The UI needs a Widget Extension `.appex`; buttons need App Intents metadata. Both need Xcode | CLT 27.3 installed 2026-12-21. It still has no `SwiftUIMacros` plugin, App Intents metadata processor or `xcodebuild`. |
| Watch companion | watchOS SDK | **Not installed** | No | WatchConnectivity is iPhone↔Watch only; there is no direct Mac↔Watch channel. A Watch remote would need Network.framework (Bonjour/TLS) between Mac and Watch, which is a network listener on the Mac. **Needs maintainer OK** (AGENTS.md: no network). |
| Unit tests | Swift Testing / XCTest | Yes | Partly | Plain `swiftc` test runner works; SwiftPM `swift test` is broken here. |

## 4. Blockers and conflicts

1. **Brief rule 7 vs. the app's purpose.** The brief says "do not simulate user activity to misrepresent presence in third-party applications." Command Jump's purpose (README, AGENTS.md) is to move the pointer so chat apps show the user as active. These cannot both hold. Options: keep the existing movement feature as-is (it is the product), or reposition around Keep Awake with movement as a secondary option. This is your call.
2. **AGENTS.md "no Xcode project, no SwiftPM, small changes over new abstractions"** vs. the brief's 13 modules with protocol-based DI. A middle path fits both: split `main.swift` into one file per responsibility (SessionCore, MovementService, PowerManagementService, ActivityDetectionService, PermissionService, History, Preferences, views) with small protocols only where tests need a fake (clock, pointer poster, power assertions, defaults). Still one `swiftc` call.
3. **Maintainer-OK items in AGENTS.md:** launch at login (login item), Watch remote control (network), any bundle-ID change (widgets/App Groups would want a real Team ID and could touch signing).
4. **No Xcode:** App Intents discovery, widgets, Control Center controls and the Watch app cannot be built and verified on this machine. Per brief rule 10 they would be marked "not done", not shipped half-working. Installing Xcode (and an Apple Developer Team for App Groups) unblocks App Intents, widgets and controls; the Watch app additionally needs the network decision.
5. **Verification limits:** pointer movement and power assertions can be unit-tested for logic, but real behaviour needs a human running the app (Accessibility permission). `pmset -g assertions` can confirm assertions from the shell.

## 5. Decisions (2026-12-21)

- Keep Awake is the default mode. Pointer movement stays as a separate, optional mode; nothing new is added to fake presence.
- Launch at login: approved (`SMAppService.mainApp`, off by default).
- Watch network link: not approved. Watch companion stays out of scope.
- P0 and P1 now with `swiftc`; P2 documented as blocked until Xcode is installed.
- Structure: modular monolith in feature folders (App, Core, Services, Features, Integrations, Shared, Resources), constructor injection, protocols only where tests need fakes. The Xcode project itself is deferred until Xcode is installed, so it can be built and verified; the folders are laid out to become its synchronized groups unchanged.

## 6. What 4.0 implements

- `SessionController` is the single source of truth (state, modes, run timer, loop), injected with `SessionSettings`, `SessionHistoryStore` and five service protocols. Window, menu bar and App Intents only call its commands, all on the main actor, each guarded by the current state (no duplicate or conflicting sessions).
- States: Running, Paused (user), Stopped. Automatic waits (input, camera, mic, lock, missing Accessibility) only hold pointer movement and are shown as badges, not as a session state.
- `PowerManagementService`: separate IOPM assertions for idle system sleep and display sleep; released on stop, pause, sleep, user switch and quit (`applicationWillTerminate`), and by the OS if the process dies.
- UI: compact menu bar panel without scrolling (status, countdown, Start/Stop, Pause/Resume, mode switches, run timer, window/settings/quit); main window with session, modes and history; `Settings` scene with General, Session, Movement, Activity, Advanced. Glass only on buttons and status badges. Semantic colors and SF Symbols; Reduce Motion turns off animations and symbol transitions; Reduce Transparency swaps glass badges for a fill; Increase Contrast strengthens secondary text and outlines badges; VoiceOver labels on the status, menu bar item, icon-only buttons and badges; Return starts/stops, ⌘P pauses, ⌘, opens Settings.
- History: JSON in Application Support, last 500 records, sessions under 1 s skipped, today's total handles sessions across midnight, Clear with confirmation.
- Preferences migration: all 3.x keys are kept; 3.x users get Move Pointer on, new installs get Keep Awake only. Reset to Defaults keeps history and the login item.
- App Intents: the eight actions, with optional duration (1–1440 min), and an `AppShortcutsProvider`. Compiled and wired through `AppDependencyManager`; **not discoverable** until built with Xcode.
- Tests: 42 Swift Testing tests in 8 suites (lifecycle, run timer, movement scheduling, modes, motion paths, settings persistence/clamping/migration/reset, history, real IOPM acquire/release).

## 7. Performance and resources

Measured on this Mac (macOS 27.2) with the window open and stopped, after a 20 s warm-up, over 45 s:

| Build | CPU time used | CPU | Memory footprint |
| --- | --- | --- | --- |
| 3.1 | 0.02 s | ~0.05 % | 39 MB |
| 4.0 | 0.05 s | ~0.1 % | 36 MB |

- Stopped, and Keep Awake without a run timer: no loop, no timers. With a run timer and Keep Awake only, the loop wakes once a minute (the countdown is drawn by `Text(timerInterval:)`). With Move Pointer, one check per second as in 3.1.
- Hot spot carried over from 3.1: with Move Pointer and the microphone check on, each check lists CoreAudio process objects (`kAudioHardwarePropertyProcessObjectList`), which dominates the per-second cost. A future change could use CoreAudio property listeners instead of polling.
- Binary: 1.07 MB (3.1: 0.53 MB), mostly SwiftUI views, App Intents and Settings.
- Not measured: CPU during a running session (starting one needs the UI). Measure with Activity Monitor or `top -pid` during a session.

## 8. P0–P2 checklist

| # | Item | Status |
| --- | --- | --- |
| P0.1 | Native Liquid Glass UI, compact layout | Done (built; not visually reviewed by a human; README screenshots not retaken) |
| P0.2 | Menu bar states, remaining time, Start/Stop/Pause, sync, no Dock icon when hidden | Done |
| P0.3 | Keep Awake via IOPM, independent system/display, released on end/quit, lifecycle | Done; assertion create/release unit-tested against real IOKit. Not checked with `pmset` during a live session |
| P0.4 | Appearance and accessibility | Done in code; not checked with VoiceOver or the accessibility display settings by a human |
| P1.5 | Animations, Reduce Motion | Done |
| P1.6 | App Intents and App Shortcuts | Code done, **not working for users**: needs Xcode's metadata step |
| P1.7 | Session history | Done |
| P1.8 | Preferences panes, launch at login, persistence, reset, permission status | Done; launch at login not tried (needs the app in /Applications) |
| P1.9 | Live Activities (moved from P2: SDK 27.3 makes ActivityKit available on macOS 27.3) | Not started. SDK compatibility confirmed with CLT 27.3; the Widget Extension, interactive buttons and lifecycle test still need Xcode 27.3 |
| P2.9 | Control Center controls | Not started: `ControlWidget` exists in SDK 27 but needs a WidgetKit extension, an App Group (Team ID signing) and Xcode |
| P2.10 | Desktop widget | Not started: same requirements as P2.9 |
| P2.11 | Apple Watch companion | Not started: no watchOS SDK; no direct Mac↔Watch API (WatchConnectivity is iPhone-only); a network link was not approved |
| — | Xcode project | Not started: needs Xcode installed to create and verify |

Needs a human with the app running: Move Pointer with Accessibility granted; `pmset -g assertions` during Keep Awake; lock/unlock and sleep/wake; VoiceOver pass; Reduce Motion/Transparency and Increase Contrast; launch at login from /Applications.
