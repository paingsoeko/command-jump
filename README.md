# Command Jump 3.1

[![Build](https://github.com/paingsoeko/command-jump/actions/workflows/build.yml/badge.svg)](https://github.com/paingsoeko/command-jump/actions/workflows/build.yml)

<p align="center"><img src="docs/screenshot.png" alt="Command Jump settings window: Start button, movement interval, style and range, run timer, and pause-while-in-use options for mouse and keyboard, camera and microphone" width="460"></p>

Formerly Jerry Jump. Settings carry over (same bundle identifier).

Native SwiftUI app for Apple Silicon Macs, macOS 27 or later. Built with the SwiftUI app lifecycle (`Window` + `MenuBarExtra` scenes), the Observation framework, Swift concurrency tasks instead of timers, and Liquid Glass button styling. Compiled in Swift 6 language mode.

1. Move Command Jump.app to your preferred permanent location before granting permission.
2. Open the app and click Start.
3. In System Settings → Privacy & Security → Accessibility, enable Command Jump. Reopen the app if macOS requests it, then click Start again.
4. Click Stop in the window or menu bar to stop.

Quitting: closing the window, ⌘Q, or Quit in the app or Dock menu only hides Command Jump. It keeps running (and moving, if started) as a menu bar icon, and the Dock icon goes away. Only **Quit Command Jump** in the menu bar panel really exits. Logging out, restarting or shutting down still work normally. Opening the app again (Finder, Spotlight, Launchpad) or clicking Open Window in the panel brings the window back.

The menu bar icon (⌘ when stopped, a filled ⌘ circle while running, a pause symbol while paused) opens a panel with the same controls as the window: Start/Stop, status, movement settings, run timer and pause settings, plus Open Window and Quit.

<p align="center"><img src="docs/menu-bar-panel.png" alt="Command Jump menu bar panel while paused: status Paused because the mouse is in use, a Stop button, movement settings, run timer, and Open Window and Quit Command Jump buttons" width="406"></p>

Settings in the main window:

- Interval: 1–120 seconds, adjusted with the slider (rounded to whole seconds).
- Range: 1–100 pixels (default 4). It sets how far each style moves:
  - Horizontal: glides left and right by the range, easing in and out over about 0.5–1.2 seconds.
  - Vertical: glides up and down by the range, easing in and out over about 0.5–1.2 seconds.
  - Circle: traces a circle with a radius of 2 × range over about 0.6 seconds, then returns to the original position.
  - Random (human-like): glides 1×–4× the range in a random, mostly sideways direction along a gently curved path. It speeds up and slows down like a hand (minimum-jerk easing), sends about 125 small moves per second with slightly uneven timing, adds a faint tremor that fades as it settles, takes longer for longer moves, and sometimes overshoots and corrects. It does not return to the starting point.
- Run timer ("Stop after"): Never, 15 minutes, 30 minutes, 1, 2, 4 or 8 hours. It counts from Start, including time spent paused, and stops Command Jump when it reaches zero. The time left appears in the window and the status line. Changing it while running applies right away, still counted from Start.

Pause while in use:

- Movement pauses while the mouse, trackpad, or keyboard has been used within the "Resume after idle" time (1–60 seconds, default 5). This is always on.
- Camera (on by default): pauses while any app is using any camera, such as during a Teams video call.
- Microphone (on by default): pauses while any app is recording audio. Music or other audio output doesn't count.
- While paused, the menu bar icon changes to a pause symbol, and the window and menu show what is in use. After everything is idle again, the full interval counts down before the next move.
- Camera and microphone are only checked for activity (CoreMediaIO / CoreAudio). Nothing is recorded, and no Camera or Microphone permission is needed.

Settings are saved automatically and restored on launch. Changing a setting while running cancels the current movement and restarts the countdown with the new interval. The app always launches stopped.

Movement works on whichever display the pointer is on, including external displays. It stays at least 6 pixels inside the screen edges (which also keeps clear of hot corners). If the pointer is resting on an edge or in a corner, it starts from just inside, and moves that would leave the screen are turned back inward, so the pointer never gets stuck at an edge. Circle animation cancels if it detects you moving the pointer or typing. The app keeps the display and system awake while running; keep the lid open. Sleep, locking the screen (detected immediately), or switching sessions stops movement. No login item is installed.

When updating, use Quit Command Jump in the menu bar panel before replacing the app. If Accessibility access stops working after replacement, remove the old Command Jump entry in Accessibility settings and add the updated app again.

Teams availability is not guaranteed. This is a locally ad-hoc-signed app, not an Apple-notarized distribution.

## Install

Download `Command-Jump-<version>.zip` from the [Releases](../../releases) page, unzip it, and move **Command Jump.app** to `/Applications`.

The app is ad-hoc signed, not notarized, so macOS blocks it the first time. Either right-click the app → **Open** → **Open**, or run:

```bash
xattr -dr com.apple.quarantine "/Applications/Command Jump.app"
```

Requirements: Apple Silicon Mac, macOS 27 or later.

## Build from source

Needs Xcode or the Apple Command Line Tools (Swift 6, macOS 27 SDK).

```bash
bash build.sh
```

This builds and signs `Command Jump.app` in the project folder. `bash build.sh --package` also writes `dist/Command-Jump-<version>.zip` and its SHA-256 checksum for a release. Version numbers are set at the top of `build.sh`.

Source layout:

- `source/main.swift` — app, UI and movement
- `source/InputMonitor.swift` — mouse, keyboard, camera and microphone activity detection
- `source/make-icon.swift` — generates the app icon at build time

Build checks verify compilation, Info.plist, and the local signature. Actual pointer movement requires Accessibility permission and must be checked on your Mac.

## Contributing

Pull requests are welcome. Run `bash build.sh` before submitting; CI builds every push and pull request. Conventions, layout and release steps are in [AGENTS.md](AGENTS.md), which AI coding agents also read.

## Privacy

Command Jump makes no network connections and collects no data. Camera and microphone are only checked for whether they are in use; nothing is recorded.

## License

[MIT](LICENSE)
