# Installing NotchFlow

Needs macOS 14 or later on Apple Silicon.

1. Open `dist/NotchFlow.dmg` and drag NotchFlow onto Applications.
   (Or unzip `dist/NotchFlow.zip` and move the app to Applications.)
2. Open NotchFlow.
3. The first time you use a voice mode, allow Microphone (and, for speech following, Speech Recognition).
4. Only if you use Privacy → Run Capture Check: allow Screen Recording, then reopen the app.

## Signing and Gatekeeper
The app is ad-hoc signed with the hardened runtime. It is not signed with a Developer ID and not notarised.
- On the Mac that built it, it opens normally.
- A copy that was downloaded or AirDropped is blocked. If you trust it, use
  System Settings → Privacy & Security → Open Anyway. Do not disable Gatekeeper.
- Rebuilding changes the signature, so macOS may ask for permissions again.

## Remove
Quit, delete the app, and if wanted delete `~/Library/Application Support/NotchFlow`.
