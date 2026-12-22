# NotchFlow 2.0 plan: notch dashboard (the plan written before building; see README for what shipped)

## What it becomes
- Click the notch: a dashboard opens, in the glass style of the reference, with a tab dock underneath.
- Drag files to the notch: it opens "Drop to Action".
- The teleprompter stays as its own tab and keeps its shortcuts.

## Dashboard columns
| Column | Content |
|---|---|
| Claude limits | 5-hour and weekly usage bars with reset times, and "last updated" |
| Shortcuts | Your own websites (name, URL, icon), added and reordered in Settings |
| Mail | Unread count, sender and subject; click to open |

## Decisions from the interview
- Claude is used mostly in the **desktop app**.
- Mail: **Gmail directly**.
- Conversions: **images and PDF, documents to PDF, extras** (text from images, background removal). No video or audio for now.
- Extra widgets: **keep Mac awake, weather, music**.
- Added: a **screenshot shelf**.

## Screenshot shelf
- Each new screenshot appears in the notch and stays **1 minute**; any number can be held, newest first.
- Drag one or several into a chat or any app, or click to copy.
- Buttons: pin (keep longer), save as PDF, remove, clear all. The minute is adjustable.
- Expiry only removes it from the notch. The original file is never deleted.
- Your settings are at defaults, so screenshots are saved as files (on the Desktop) after the corner thumbnail
  goes. For them to reach the notch at once, turn that thumbnail off: Shift-Command-5, Options,
  Show Floating Thumbnail. You change this yourself.
- Needs permission to read the screenshot folder. Clipboard screenshots (with Control) are caught from the
  clipboard, which newer macOS may ask you to allow.

## Extra widgets
- **Keep awake:** a toggle with 30 min / 1 h / until off, using a standard power assertion. Closing the lid still sleeps the Mac.
- **Weather:** a city you type, from a free service with no key (Open-Meteo, to be confirmed). Sends the city's location to it.
- **Music:** track and play/pause/skip for Spotify and Apple Music. Other players and browser audio are not covered.

## Claude limits: data source
- **Planned:** Claude Code passes `rate_limits` (5-hour and 7-day `used_percentage`, `resets_at`) to its status line
  script. A small script saves those numbers to a local file that NotchFlow reads.
  - Pro, Max or Ultra only; appears after the first response of a session.
  - Figures are only as fresh as your last Claude Code session.
  - The docs do not say whether the status line runs in the desktop app. Test this first.
  - Needs one addition to `~/.claude/settings.json`, made only with your approval.
- **Rejected:** reading Claude Code's sign-in token and calling the undocumented usage endpoint, as many menu-bar
  apps do. Anthropic's terms do not permit other tools to use subscription credentials.
- **Fallback:** a button that opens the usage page on claude.ai.

## File conversion (Drop to Action)
Output is saved beside the original; originals are never overwritten.

| Input | Actions | Uses | Caveat |
|---|---|---|---|
| Any files | Zip, unzip, AirDrop, hold on a shelf | built in | No RAR / 7z |
| PNG, JPEG, HEIC, TIFF, AVIF | Convert between them, resize, compress | ImageIO | |
| WebP | Read and convert from | ImageIO | Writing WebP needs `cwebp` (installed here) |
| Images | Combine into one PDF, extract text, remove background | PDFKit, Vision | |
| PDF | To PNG/JPEG, merge, split, compress, extract text | PDFKit | Compressing lowers quality |
| DOCX, RTF, TXT, HTML | To PDF, or between text formats | AppKit, textutil | Complex layouts change |
| PDF to DOCX | Text only | PDFKit | Layout is lost |
| Pages, Keynote, Numbers, PPTX, XLSX | To PDF | driving the Apple apps | Untested; automation permission |
| Video | MOV to MP4, compress, extract M4A, make GIF | AVFoundation | |
| MP3 / WebM output | Optional | `ffmpeg` (installed here) | Not available on a Mac without it |

## Mail: Gmail over IMAP
- You create a Google **app password** (needs 2-step verification) and type it into NotchFlow yourself; it is
  stored in the Keychain.
- Shows unread count, sender and subject; click opens Gmail. NotchFlow never sends, deletes or marks mail.
- An app password grants wide access to the account; revoke it in Google's settings at any time.
- Work or school accounts may not allow app passwords.

## Order of work
1. Check on the real screen: hover, click-through, dragging into and out of the notch. Test whether the desktop
   app runs the status line.
2. Screenshot shelf.
3. Dashboard with tabs, website shortcuts, keep awake.
4. Drop to Action: zip, images, PDF, then documents and extras.
5. Gmail.
6. Claude limits, weather, music.

If the desktop app does not supply the limits, that column becomes a button to the usage page, or shows figures
from your last terminal session. There is no permitted way found to get them live otherwise.

## What changes from 1.0
NotchFlow will use the network (website icons, weather, Gmail), so the "no network" wording
in the app must be updated.

## Sources
- https://code.claude.com/docs/en/statusline
- https://code.claude.com/docs/en/legal-and-compliance
