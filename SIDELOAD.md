# Playa — sideload build (free Apple ID, just your iPhone)

This replaces TestFlight for now. TestFlight requires a paid Apple Developer
Program account ($99/yr); with a free Apple ID the same app is installed as a
sideloaded `.ipa` instead. Background audio, the lock-screen card, and pitch
shift all work this way — none of them need a paid entitlement.

## What was added

- `project.yml` — XcodeGen definition. Generates the Xcode project in CI so
  no Mac and no committed `.xcodeproj` are needed. **Edit one line before
  first use:** change `com.yourname.playa` (and `com.yourname`) to your own
  reverse-domain prefix, e.g. `com.hakim.playa`.
- `.github/workflows/build-ipa.yml` — GitHub Actions workflow. On a free
  macOS runner it generates the project, builds an **unsigned**
  `Playa-unsigned.ipa`, and uploads it as a downloadable artifact.
- `.gitignore` — keeps build output, generated project, and `.ipa` files out
  of git.

## One-time setup

1. **Push this folder to a private GitHub repo.** From this directory in
   PowerShell:
   ```powershell
   git init
   git branch -M main
   git add .
   git commit -m "Playa sideload build"
   git remote add origin https://github.com/YOUR-USERNAME/playa.git
   git push -u origin main
   ```
2. **Get a YouTube Data API v3 key** (needed for Search): Google Cloud
   Console > enable "YouTube Data API v3" > create an API key. No billing
   required for personal quota.
3. **Add the key as a repo secret:** repo > Settings > Secrets and variables
   > Actions > New repository secret, name `YOUTUBE_API_KEY`, value = key.
   Never commit the real key. Without it the app builds but Search fails
   with "missing API key".

## Build and install loop

1. Push to `main` (or Actions tab > "Build unsigned IPA" > Run workflow).
2. Wait ~5 min. First runs may fail — this code has never compiled, and
   `Playa/Services/YouTubeStreamService.swift` (YouTubeKit API names) is the
   most likely error. Open the failed step's log; fixes are ordinary Swift
   edits you can push from Windows and rebuild. Budget a few iterations.
3. Open the finished run > Artifacts > download `Playa-unsigned-ipa`, unzip
   to get `Playa-unsigned.ipa`.
4. **Install with Sideloadly** (Windows, https://sideloadly.io/):
   install iTunes/iCloud for Windows from Apple's site (not Microsoft
   Store, for drivers), plug in the iPhone, drag the `.ipa` in, enter your
   free Apple ID, Start.
5. On the iPhone: Settings > General > VPN & Device Management > trust your
   developer certificate, then launch Playa.

## Limits to expect

| Item | Free Apple ID sideload |
|---|---|
| App validity | 7 days, then re-run Sideloadly (its auto-refresh can do this on your network) |
| Sideloaded apps at once | 3 |
| Lock-screen / background play / pitch | Works — `UIBackgroundModes: audio` is in the bundle, not a restricted entitlement |
| TestFlight | Not available until you enrol in the paid program |

## If you later get the paid account

The same `project.yml` is the starting point: set your real Team ID and
bundle ID, add an App Store Connect app record and an App Store Connect API
key, and swap the workflow's unsigned build for
`xcodebuild archive` + `-exportArchive` with an `ExportOptions.plist`
(App Store Connect distribution) — or upload the archive from Xcode /
Transporter. No source changes needed.
