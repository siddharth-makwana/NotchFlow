# Test results — 22 December 2026
MacBook Air (Mac17,3, M5), macOS 27.2.1, Xcode 27.3. Release build, arm64.

## 1. Automated unit tests: 32 passed, 0 failed
Parsing and pause markers (incl. Hindi), Markdown stripping, scroll timing and pauses, line mapping and reading-line
position, speech alignment (noisy, skipped, ad-lib, Hindi), voice detection, notch and placement geometry,
shortcut conflicts, persistence, backup recovery.

## 2. Automated self-test of the installed app (copied from the DMG to /Applications)
```
PASS  Display detected — Built-in Retina Display 1470x956
PASS  Notch detected — 179x32 pt
PASS  Overlay centred on notch — offset 0.0 pt
PASS  Overlay top edge at screen top — (441.0, 770.0, 588.0, 186.0)
PASS  Overlay visible and expanded
PASS  Overlay above menu bar level
PASS  Overlay never takes keyboard focus
PASS  Overlay joins all Spaces and full screen
PASS  Text is clipped to its own area
PASS  Automatic scrolling advances — 6.7 words in 3 s at 200 wpm
PASS  Pause holds position
PASS  Frame clock stops when paused
PASS  Reading position saved on the script
PASS  Manual scroll moves forward
PASS  Restart returns to the beginning
PASS  All default hot keys registered while visible — 7 of 7
PASS  Hot key event reaches its action
PASS  Overlay hides after collapse animation
PASS  Only start and show/hide stay registered when hidden
PASS  Every placement stays on screen
PASS  A zero-size resize leaves the window unchanged — (455.0, 405.0, 560.0, 180.0) → (455.0, 405.0, 560.0, 180.0)
PASS  Floating window resizes from its corner — (455.0, 365.0, 640.0, 220.0)
PASS  Private mode sets sharingType none
PASS  Missing display falls back to an attached one
PASS  Editing a script updates the prompter
PASS  Export and import txt
PASS  Export and import md
PASS  Export and import docx
PASS  Import PDF
PASS  Create and duplicate scripts
PASS  Delete scripts
PASS  Settings and library persist
PASS  20,000-word script loads — 0.64 s including 0.6 s settle
PASS  Scrolling a long script stays light — 15.6% of one core
PASS  Idle CPU — 1.00% of one core
PASS  Memory footprint — 49 MB with the long script
PASS  All settings panes open in light and dark

All checks passed.
```
The hot-key check sends a synthetic Carbon event; it does not press physical keys.

## 3. Checked by eye
Window captures of the live overlay, main window, sidebar and welcome screen (and its "Show the Teleprompter"
button); render snapshots of the overlay (notch, hover dock, light theme, floating, bottom centre), settings panes and
icon. The ZIP extracts with a valid signature. `spctl` rejects the app, as expected for an ad-hoc signature.

## 4. Needs you (NOT tested)
The voice and speech code has never run, including the permission requests.

- [ ] The overlay sits flush with the physical notch
- [ ] Test Microphone, then Voice activated mode
- [ ] Speech following in English (and Hindi if wanted), and its accuracy
- [ ] Hover dock appears; its buttons respond; clicks just below the panel reach the app behind
- [ ] ⇧⌘P / ⇧⌘H and the other shortcuts from another app; recording a new shortcut
- [ ] Expand/collapse animation smoothness; two-finger scroll; dragging a floating window
- [ ] Menu bar menu; Import panel and drag-and-drop
- [ ] Privacy → Run Capture Check
- [ ] Google Meet, Zoom, Teams, QuickTime, OBS, ⇧⌘5 recording
- [ ] Over a full-screen app
- [ ] Sleep and wake while playing
- [ ] External display: connect, choose, disconnect
- [ ] Launch at login, hidden Dock icon, VoiceOver, Reduce Motion
