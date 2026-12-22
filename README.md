<img src="docs/images/icon.png" width="96" alt="NotchFlow icon">

# NotchFlow

A native, free, local teleprompter that hangs from the MacBook camera notch.
Swift, SwiftUI and AppKit; no third-party code, accounts, analytics or API keys.

![Teleprompter under the notch](docs/images/overlay.png)

Controls appear in a dock when you point at it:

![Hover dock](docs/images/overlay-dock.png)

*Images are renders from the app's self-test.*

## Features
- Grows out of the camera notch; also top, bottom, corner and floating placements, per display
- Automatic, voice-activated and speech-following scrolling (the voice modes are not yet tested with a real voice)
- Script library with search, autosave, and TXT / Markdown / PDF / DOCX import
- Fonts, colours, themes, glass finish, mirror mode, reading profiles
- Remappable global shortcuts, menu bar controls
- Optional private-notes mode, [with limits](docs/KNOWN_LIMITATIONS.md)

## Install
Build it (below), then follow [docs/INSTALL.md](docs/INSTALL.md). Requires macOS 14+ on Apple Silicon.

## Use
| Task | How |
|---|---|
| Start / pause | ⇧⌘P, the dock under the prompter, the menu bar icon or the toolbar |
| Show / hide | ⇧⌘H |
| Restart, speed, move | ⇧⌘R, ⇧⌘↑↓, ⇧⌘←→ (while the prompter is visible) |
| Controls | Point at the prompter; a dock appears underneath |
| Scroll by hand | Two-finger scroll over the text |
| Pause markers | `[Short Pause]` 1 s, `[Pause]` 2 s, `[Long Pause]` 4 s, `[Pause 6]` |

Scrolling modes (Scrolling section): **Automatic**; **Voice activated** (moves while you speak);
**Speech following** (recognises your words and jumps to where you are).

Data is stored in `~/Library/Application Support/NotchFlow` (one-generation backups kept).

## Source layout
- `Sources/Core` — pure logic: parsing, scroll engine, speech alignment, voice detection, layout, shortcuts, persistence
- `Sources/App` — overlay window, rendering, audio and speech, displays, hot keys, capture check, UI
- `Tests/CoreTests` — unit tests
- `NotchFlow.xcodeproj` — open in Xcode; `Package.swift` is only for the unit tests

## Build
    ./scripts/build.sh
Output goes to `dist/`.

See [test results](docs/TEST_RESULTS.md) and [known limitations](docs/KNOWN_LIMITATIONS.md).
