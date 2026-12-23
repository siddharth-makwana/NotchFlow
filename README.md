<img src="docs/images/icon.png" width="96" alt="NotchFlow icon">

# NotchFlow

Two tools for the MacBook camera notch, in one app: a **teleprompter** and a separate **dashboard**.
Swift, SwiftUI and AppKit; free, with no third-party code or analytics. Data stays on this Mac, unless you choose a
cloud model for AI NotchFlow.

![NotchFlow in action](docs/media/demo.webp)

[Watch the video (MP4, 24 s)](docs/media/demo.mp4)

*Recorded from the app's own windows on a plain backdrop. Calendar, music, mail, weather and Claude figures are sample
data. In the AI scene a computer-generated voice clip stands in for live audio; the transcription and the answer are real.*

![Teleprompter under the notch](docs/media/teleprompter.png)

## Features
- Grows out of the camera notch; also top, bottom, corner and floating placements, per display
- Automatic, voice-activated and speech-following scrolling (the voice modes are not yet tested with a real voice)
- Script library with search, autosave, and TXT / Markdown / PDF / DOCX import
- Fonts, colours, themes, glass finish, mirror mode, reading profiles
- Remappable global shortcuts
- Optional private-notes mode, [with limits](docs/KNOWN_LIMITATIONS.md)

## Dashboard
Double-tap the notch to open it, and double-tap the panel (or click ✕ at its top left) to close it. Drag the grip beside ✕ to put the open dashboard anywhere on the screen; it reopens there, and a double-click on the grip returns it to the notch. The power button at the top right quits NotchFlow. Tabs float under the panel; the teleprompter button among them opens the prompter.

![Home: player and calendar](docs/media/home.png)

- **Home:** Spotify / Apple Music player and your next events from Calendar
- **Screenshot shelf:** new screenshots stay in the notch for a minute; click to copy or drag into any app; tick several to make one PDF; pinned files stay after a restart
- **Actions:** drag files to the notch, or click an action to choose them, to zip, convert, combine, compress, read text or cut out a background
- **Widgets:** website shortcuts, Gmail unread (app password in the Keychain), Claude limits from Claude Code's status line, weather (Open-Meteo), keep Mac awake

| Screenshots | Actions |
|---|---|
| ![Screenshot shelf](docs/media/screenshots.png) | ![File actions](docs/media/actions.png) |
| **Widgets** | **AI NotchFlow** |
| ![Widgets](docs/media/widgets.png) | ![AI NotchFlow](docs/media/ai-notchflow.png) |

## Lives in the notch
No Dock icon or window at launch, and an installed copy opens when you log in (switch it off in Dashboard Settings,
where Quit also is). A menu bar icon appears only when there is no notch to click or the dashboard is off.

## AI NotchFlow
Its own button on the dashboard, off until you start it. It listens to the Mac's sound and your microphone (a switch turns yours off), writes it down with Apple's
on-device speech recognition and asks a model for a suggested answer. It needs Screen & System Audio Recording and
Speech Recognition permission. Tell people before transcribing them.

The menu at the top right of its screen chooses the model, also while it is listening:

- **On this Mac (the default):** any chat model you have in [Ollama](https://ollama.com). Nothing is recorded or
  leaves the computer.
- **Cloud:** Claude, or any provider that accepts the OpenAI chat-completions format (OpenAI, Gemini, Groq,
  OpenRouter and others). Add one under Dashboard Settings → AI NotchFlow with its model name and your API key. The
  key is stored in the Keychain. The sound still never leaves the Mac, but the words heard, yours and other people's,
  are sent to that provider for each answer, and its use is charged to your key.

## Install
Build it (below), then follow [docs/INSTALL.md](docs/INSTALL.md). Requires macOS 14+ on Apple Silicon.

## Use
| Task | How |
|---|---|
| Start / pause | ⇧⌘P, the dock under the prompter, or the toolbar |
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
- `Sources/Hub` — the dashboard and AI NotchFlow: panel, shelf, file actions, mail, widgets, transcription
- `Sources/App` — overlay window, rendering, audio and speech, displays, hot keys, capture check, UI
- `Tests/CoreTests` — unit tests
- `NotchFlow.xcodeproj` — open in Xcode; `Package.swift` is only for the unit tests

## Build
    ./scripts/build.sh
Output goes to `dist/`.

See [test results](docs/TEST_RESULTS.md) and [known limitations](docs/KNOWN_LIMITATIONS.md).
