<img src="docs/images/icon.png" width="96" alt="NotchFlow icon">

# NotchFlow

Two tools for the MacBook camera notch, in one app: a **teleprompter** and a separate **dashboard**.
Swift, SwiftUI and AppKit; free, with no third-party code or analytics. Data stays on this Mac.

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

## Dashboard
![Notch dashboard (sample data)](docs/images/dashboard.png)

Click the notch (opening on hover can be turned on in its settings). It has its own menu bar icon and settings, and steps aside while the teleprompter is up. Its **Prompter** button opens the teleprompter.

- **Screenshot shelf:** new screenshots stay in the notch for a minute; click to copy or drag into any app; tick several to make one PDF; pinned files stay after a restart
- **Drop to Action:** drag files to the notch, or click an action to choose them, to zip, convert, combine, compress, read text or cut out a background
- **Website shortcuts**, **keep Mac awake**, **weather** (Open-Meteo), **Spotify / Music** controls
- **Gmail** unread senders and subjects, with an app password kept in the Keychain
- **Claude limits**, from Claude Code's status line (see [limitations](docs/KNOWN_LIMITATIONS.md))

## AI NotchFlow
Its own button on the dashboard, off until you start it. It listens to the Mac's sound, writes it down with Apple's
on-device speech recognition and asks a Llama model in [Ollama](https://ollama.com) on this Mac for a suggested
answer. Nothing is recorded or leaves the computer. It needs Screen & System Audio Recording and Speech Recognition
permission. Tell people before transcribing them.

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
- `Sources/Hub` — the dashboard: panel, shelf, file actions, mail and widgets
- `Sources/App` — overlay window, rendering, audio and speech, displays, hot keys, capture check, UI
- `Tests/CoreTests` — unit tests
- `NotchFlow.xcodeproj` — open in Xcode; `Package.swift` is only for the unit tests

## Build
    ./scripts/build.sh
Output goes to `dist/`.

See [test results](docs/TEST_RESULTS.md) and [known limitations](docs/KNOWN_LIMITATIONS.md).
