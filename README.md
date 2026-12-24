# Command Jump 4.0

[![Build](https://github.com/paingsoeko/command-jump/actions/workflows/build.yml/badge.svg)](https://github.com/paingsoeko/command-jump/actions/workflows/build.yml)

<p align="center"><a href="https://github.com/paingsoeko/command-jump/releases/latest"><img src="https://img.shields.io/github/v/release/paingsoeko/command-jump?style=for-the-badge&logo=apple&label=Download&color=0A84FF" alt="Download the latest release"></a></p>

<p align="center"><img src="docs/screenshot.png" alt="Command Jump main window during a session: time left, Stop and Pause buttons, Keep Awake and Move Pointer switches, Stop after menu, and today's history" width="440"></p>

A small native menu bar utility for Apple Silicon Macs, macOS 27 or later, that keeps your Mac awake. SwiftUI app lifecycle (`Window`, `Settings` and `MenuBarExtra` scenes), the Observation framework, Swift concurrency instead of timers, Liquid Glass controls. Swift 6 language mode. Formerly Jerry Jump; settings carry over (same bundle identifier).

## What's new in 4.0

- **Keep Awake** is now the main mode and works without moving the pointer or any permission. **Move Pointer** is a separate, optional mode.
- **Pause and Resume** a session. The run timer waits while it's paused.
- **Simpler main window**: status, controls and modes on top, your session history below.
- **Compact menu bar panel** that no longer scrolls, and the time left next to the menu bar icon.
- **Settings window** (⌘,) with General, Session, Movement, Activity and Advanced panes. Movement and activity options moved here from the main window.
- **Session history**, stored only on your Mac.
- **Launch at login**, off by default.
- **Accessibility**: respects Reduce Motion, Reduce Transparency and Increase Contrast.

Upgrading from 3.x keeps your settings, and Move Pointer stays on.

## Modes

A session runs one or both modes. Turn them on and off with the switches in the window or menu bar panel, even during a session.

- **Keep Awake** (default): holds macOS power assertions (`IOPMAssertion`) so the Mac doesn't idle to sleep. In Settings › Session you choose whether it prevents idle system sleep, keeps the display on, or both. No permission needed. Check it with `pmset -g assertions`.
- **Move Pointer** (optional, off by default): moves the pointer a few pixels at a set interval. Needs Accessibility permission.

## Using it

1. Move Command Jump.app to its permanent place (for example `/Applications`).
2. Open it and click **Start**. With Move Pointer on, allow Command Jump in System Settings › Privacy & Security › Accessibility.
3. **Pause** releases the power assertions and stops movement; the run timer stops counting. **Resume** picks up where you left off. **Stop** ends the session.

In the window, Return starts or stops and ⌘P pauses or resumes. While movement waits, small badges show why, such as Mouse, Camera or Screen locked.

States: **Running**, **Paused** (by you) and **Stopped**. The menu bar icon shows the state (⌘ stopped, filled ⌘ circle running, outlined circle while movement waits, pause symbol paused) and, with a run timer, the minutes left. Its panel has status, Start/Stop, Pause/Resume, the mode switches and the run timer, without scrolling. The buttons at the bottom open the window, open Settings and quit.

<p align="center"><img src="docs/menu-bar-panel.png" alt="Command Jump menu bar panel: time left, Stop and Pause buttons, mode switches, Stop after menu, and buttons for Open Window, Settings and Quit" width="320"></p>

Quitting: closing the window or ⌘Q only hides Command Jump; it keeps running in the menu bar and the Dock icon goes away. Only **Quit** in the menu bar panel exits (power assertions are released and the session is recorded). Logging out, restarting and shutting down work normally.

## Settings (⌘,)

<p align="center"><img src="docs/settings.png" alt="Command Jump Settings window with General, Session, Movement, Activity and Advanced tabs; Movement shows the interval, style and range" width="480"></p>

- **General**: Launch at login (off by default, uses `SMAppService`; it only opens the menu bar app, it doesn't start a session). Show time left in the menu bar.
- **Session**: which modes Start uses, Stop after (Never, 15 or 30 minutes, 1, 2, 4 or 8 hours), and the Keep Awake options. The run timer counts running time only; paused time doesn't count. Changing it during a session applies right away.
- **Movement**: interval 1–120 s, style and range 1–100 px (default 4).
  - Horizontal / Vertical: glides back and forth by the range, easing in and out over about 0.5–1.2 s.
  - Circle: traces a circle with a radius of 2 × range, then returns to the start.
  - Random: glides 1×–4× the range along a gently curved path and doesn't return to the start.
- **Activity**: pointer movement waits while the mouse, trackpad or keyboard was used within "Resume after idle" (1–60 s, default 5; always on), while any camera is in use (on by default), or while any app records audio (on by default). After everything is idle the full interval counts down again. Camera and microphone are only checked for activity (CoreMediaIO / CoreAudio); nothing is recorded and no permission is needed. Keep Awake isn't affected.
- **Advanced**: permission status with a shortcut to Accessibility settings, history size and Clear History, and Reset to Defaults (keeps history and launch at login).

Settings save automatically. The app always launches stopped.

## Sleep, lock and other events

- Sleep you choose (lid closed, Apple menu › Sleep) ends the session: power assertions only prevent *idle* sleep.
- Locking the screen holds pointer movement until you unlock; Keep Awake continues.
- Switching to another user ends the session.
- Movement stays at least 6 px inside the screen edges on whichever display the pointer is on, and stops the moment you move the mouse or type.

## History

The main window shows today's total and the last five sessions. Each record has start, end, active duration, modes used and why it ended. It's stored only on this Mac (`~/Library/Application Support/Command Jump/history.json`, last 500 sessions) and never includes input, app names or screen content. Clear it from the window or Settings › Advanced.

## Shortcuts

The app contains App Intents for Start Session, Stop Session, Pause Session, Resume Session, Start Keep Awake, Stop Keep Awake (each start with an optional duration in minutes), Get Session Status and Get Remaining Time. **They don't appear in Shortcuts or Spotlight yet**: the system finds intents through metadata that Xcode generates at build time, and `build.sh` uses plain `swiftc`. See [docs/modernization-audit.md](docs/modernization-audit.md).

## Install

Download `Command-Jump-<version>.zip` from the [latest release](https://github.com/paingsoeko/command-jump/releases/latest), unzip it, and move **Command Jump.app** to `/Applications`.

The app is ad-hoc signed, not notarized, so macOS blocks it the first time. Either right-click the app → **Open** → **Open**, or run:

```bash
xattr -dr com.apple.quarantine "/Applications/Command Jump.app"
```

When updating, Quit from the menu bar panel before replacing the app. If Accessibility stops working after an update, remove the old entry in Accessibility settings and add the app again.

## Build from source

Needs Xcode or the Apple Command Line Tools (Swift 6, macOS 27 SDK).

```bash
bash build.sh
```

```bash
bash build.sh --test
```

```bash
bash build.sh --package
```

`build.sh` builds and signs `Command Jump.app`; `--test` builds and runs the unit tests (Swift Testing); `--package` also writes `dist/Command-Jump-<version>.zip` and its SHA-256 checksum. Version numbers are at the top of `build.sh`.

Source layout (`source/`):

| Folder | Contents |
| --- | --- |
| `App/` | `@main` app and scenes, `AppDelegate` (quit behaviour, Dock icon) |
| `Core/` | `SessionController` (the single session state), `SessionSettings`, models |
| `Services/` | Power assertions, pointer movement, activity detection, permissions, login item |
| `Features/` | `Session/` (main window, shared controls), `MenuBar/`, `Preferences/`, `History/` |
| `Integrations/` | App Intents |
| `Shared/` | Formatting helpers |
| `Resources/` | `make-icon.swift`, run at build time to draw the icon |

Tests are in `tests/`. Pointer movement needs Accessibility permission, so it has to be checked on a real Mac.

## Contributing

Pull requests are welcome. Run `bash build.sh` and `bash build.sh --test` before submitting; CI runs both. Conventions, layout and release steps are in [AGENTS.md](AGENTS.md), which AI coding agents also read.

## Privacy

Command Jump makes no network connections and collects no data. Camera and microphone are only checked for whether they're in use. Session history stays on your Mac.

## License

[MIT](LICENSE)
