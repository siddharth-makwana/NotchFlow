# Known limitations

## Screen-capture privacy (read this)
"Private presenter notes" sets `NSWindow.sharingType = .none`. macOS does not promise that this hides a window;
newer ScreenCaptureKit capture can include it. **No capture app has been tested.** Treat the prompter as visible
to your audience until you have checked: share one window rather than the screen, or use another display.

## Voice and speech
- Not yet tried with a real voice. The logic is unit-tested with simulated levels and transcripts.
- Voice detection is loudness-based (high-pass filter and adaptive noise floor). A loud TV or another speaker can trigger it.
- Speech following depends on Apple's recogniser; numbers ("3" vs "three"), names and mixed languages may not match.
- On this Mac, on-device recognition is present for en-US and en-IN, not for hi-IN or en-GB. For those, add the language
  under System Settings → Keyboard → Dictation, or opt in to Apple server recognition. Voice-activated mode needs neither.
- Dictation may need to be enabled for recognition to start.

## Windows and displays
- The system decides what appears above secure screens (lock screen, password prompts) and some full-screen games.
- The panel covers the menu bar area beside the notch while shown.
- Offsets do not apply in Camera Notch placement; use another placement to move it.
- Only the built-in notched display was available for testing; external displays are untested on hardware.

## Dashboard
- **Claude limits:** figures come from Claude Code's status line, after the first reply in a session, so they are only
  as fresh as your last session. It is not confirmed that the Claude desktop app runs a status line.
- **Screenshot shelf:** with macOS's floating thumbnail on, a screenshot arrives only after the thumbnail goes. A
  screenshot saved to a folder other than the one set in the screenshot toolbar is not seen. Clipboard capture treats
  any picture copied without a file or text as a screenshot.
- **Drop to Action:** converting Word and similar files keeps text and simple layout, not complex design. PowerPoint,
  Excel and Apple's formats need Keynote, Numbers or Pages and permission to control them (not yet tried). There is no
  RAR, 7z, video or audio conversion.
- **Gmail:** needs an app password, which grants wide access to the account; some work accounts do not allow one.
- **Music:** Spotify and Apple Music only.
- The dashboard is on the notched display only.

## Other
- Global shortcuts override the same keys in other apps (⇧⌘P, ⇧⌘←/→ are common). Remap them if needed.
- It collapses automatically when a script finishes (optional), not on pause.
- OpenDyslexic is not bundled. Install it in Font Book and the Dyslexic option uses it.
- Imported PDF and Word files become plain text; scanned PDFs have no text to import.
- Launch at login may need approval in System Settings for an ad-hoc signed app.
- On this Mac, Xcode prints CoreSimulator / CoreDevice plug-in warnings during builds (its first-launch components
  look out of date). The macOS build is unaffected.

## AI NotchFlow
- Needs Ollama with a model such as `llama3.2` (NotchFlow does not download one), or a cloud model with your own API key.
- With a cloud model, the words heard are sent to that provider. Only the model on this Mac keeps everything local.
- Cloud models were tested against a stand-in server that speaks Claude's format and the OpenAI one, not yet with a
  real key. Claude models that cannot take an effort setting, such as Claude Haiku 4.5, are refused by the API.
- Suggested answers can be wrong, most of all from a small local model. Check before repeating them.
- It hears everything the Mac plays and cannot tell speakers apart. Your own words are answered only when they sound like a question. With speakers on, the microphone
  also picks up the Mac; NotchFlow drops most of that echo, headphones avoid it.
- On-device speech recognition must be installed for your language.
