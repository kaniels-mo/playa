# Building Playa from Windows

Xcode is macOS-only, and Playa has never been compiled — so the first build needs
a real Mac with a human at the keyboard to fix compile errors (see
[PLAN.md](PLAN.md) Phase 0). After that first pass, you never need a Mac again:
CI can produce the `.ipa` and you install it from Windows over USB.

This guide is written for a Windows-only setup with an iPhone on a USB cable.

---

## 0. TL;DR — the recommended path

1. **Push `Playa/` to a private GitHub repo** from this machine (§1, Step A).
2. **Rent a MacinCloud Pay-As-You-Go Mac** — from $1/hour — and connect with
   Windows' built-in Remote Desktop Connection (§1, Steps B–C).
3. **On the remote Mac:** clone the repo, follow
   [README.md](README.md) "One-time Xcode setup" steps 1–6, and fix the
   first-compile errors. Budget **1–3 hours** of rented time (§1, Step D).
4. **Archive → export the `.app` → wrap in `Payload/` → zip → rename `.ipa`**,
   push the `.ipa` back through the same repo, download it on Windows
   (§1, Steps E–F).
5. **Install with Sideloadly** over USB using a free Apple ID (§2).
6. **All later rebuilds: GitHub Actions macOS runner** — copy-paste workflow in
   §3, $0 on the free tier, no Mac involved. Sideloadly installs each new build.

Total out-of-pocket for the first build: roughly **$3–$5 of rented Mac time**,
plus $0 for everything after it.

---

## 1. First build: rent a cloud Mac

You need an interactive Xcode session for the first pass, because:

- The code has never been compiled. Expect a batch of errors, concentrated in
  `Services/YouTubeStreamService.swift` — YouTubeKit's extraction API drifts
  between releases, and Xcode's quick-fix (`⌘.`) on each red error is by far the
  fastest way to find the current method names.
- Signing, the Background Modes capability, and the `YOUTUBE_API_KEY` Info row
  are all GUI steps the first time.

A remote Mac **cannot see your USB-attached iPhone**, so the remote Mac only
*builds*; installing happens from Windows with Sideloadly (§2).

### Step A — Get the project onto GitHub (recommended transfer)

Do this once from Windows. Every later sync to the Mac is then just `git pull`.

1. Create a repo at <https://github.com/new> — name it `playa`, set it to
   **Private**, and do **not** add a README or `.gitignore` (the push below
   supplies everything).

2. In PowerShell, from the delivery folder — safe to paste as one block:

```powershell
cd C:\Users\Claude\Documents\Playa-claude-code-ready\Playa

# Keep Xcode/macOS junk out of the repo before the first commit.
# -Encoding ascii avoids a UTF-8 BOM, which would break the first pattern.
Set-Content -Encoding ascii .gitignore @(
  '.DS_Store', 'xcuserdata/', '*.xcuserstate',
  'build/', 'DerivedData/', 'Payload/', '*.ipa', '*.xcarchive'
)

git init
git branch -M main
git add .
git commit -m "Playa: initial source drop (never compiled)"
git remote add origin https://github.com/YOUR-USERNAME/playa.git
git push -u origin main
```

   The first `git push` opens a browser window to authenticate — sign in to
   GitHub and approve. (If you'd rather use the CLI, `winget install
   GitHub.cli`, then `gh auth login` and `gh repo create playa --private
   --source=. --push` replaces the last two commands.)

3. **Never commit your YouTube Data API key.** It gets typed into Xcode's Info
   tab on the Mac (README step 5). If you later add a `project.yml` (§3), keep
   the key as a placeholder there and inject the real value from a GitHub
   Actions secret.

**Fallback transfers**, if you'd rather not use git:

- **MacinCloud's own file transfer.** Managed plans expose a web file-management
  portal, and some plans allow RDP folder redirection (in Remote Desktop
  Connection: **Show Options → Local Resources → More… → tick your drive**),
  which mounts a Windows folder inside the remote session. Availability varies
  by plan tier, so treat this as a convenience, not a guarantee.
- **A cloud-drive link.** Zip the folder
  (`Compress-Archive -Path . -DestinationPath ..\playa.zip`), upload to
  OneDrive or Google Drive, create a share link, then download it in Safari on
  the remote Mac. Simple, but you have to re-upload by hand on every change —
  which is exactly the friction git removes.

### Step B — Rent the Mac

1. Go to <https://www.macincloud.com/pages/payg.html> and pick the
   **Pay-As-You-Go** plan. As of July 2026 it starts at **$1/hour or $4/day**,
   with a **minimum prepaid credit of 25 hours or 7 days**; credits expire after
   60 consecutive days without accessing the server. Verify current numbers at
   checkout — pricing changes.
2. Choose an **Apple Silicon (M1/M2/M4)** server with a recent macOS. These are
   physical Macs with Xcode and developer tools pre-installed, not VMs.
3. Sign up and pay. You'll receive a "Getting Started" email with your server
   hostname, username, password, and a downloadable bundle of `.rdp`
   connection files.

Note the plan sizing: daily rate beats hourly if you expect more than four hours
of fiddling, and a first compile-fix session realistically runs **1–3 hours**.

### Step C — Connect from Windows

No extra software needed — Windows ships with an RDP client.

1. Press **Start**, type **Remote Desktop Connection**, open it. (Or double-click
   the `.rdp` file from the MacinCloud email, which pre-fills everything.)
2. Computer: `YOUR-SERVER-NAME.macincloud.com`. Enter the username and password
   from the email.
3. Before connecting, open **Show Options**:
   - **Display →** set full screen, so Xcode isn't cramped.
   - **Local Resources → Clipboard** ticked, so you can copy error text between
     the Mac and Windows.
   - **Local Resources → More… →** tick a local drive if you want the folder
     redirection fallback from Step A.
4. Connect. You get a full macOS desktop in a window.

### Step D — Build it on the Mac

In the remote session:

1. Open **Terminal** and clone:

   ```bash
   cd ~/Documents
   git clone https://github.com/YOUR-USERNAME/playa.git
   cd playa
   ```

   For a private repo, GitHub will ask for a username and a **personal access
   token** (not your password) — create one at
   <https://github.com/settings/tokens> with `repo` scope.

2. Follow **[README.md](README.md) → "One-time Xcode setup", steps 1–6**, exactly
   as written. In short: create the `Playa` iOS App project (SwiftUI, iOS 17
   minimum), delete the template's `ContentView.swift` and `PlayaApp.swift`, drag
   in `App/`, `Models/`, `Services/`, `Views/`, add the YouTubeKit SPM package,
   enable **Background Modes → Audio**, add the `YOUTUBE_API_KEY` Info row, and
   set Team to your personal Apple ID.

3. **Fix the compile errors.** This is the part that needs a human. Order of
   attack, per [CLAUDE.md](CLAUDE.md):
   - `Services/YouTubeStreamService.swift` first — `filterAudioOnly()`,
     `highestAudioBitrateStream()`, `fileExtension`, `includesAudioTrack` are the
     names most likely to have moved. Check the resolved YouTubeKit version's
     README.
   - Then whatever else surfaces. Build with **⌘B** and work down the list.

4. **Commit the working project from the Mac** so Windows-side CI can use it
   later:

   ```bash
   git add -A
   git commit -m "First successful compile; Xcode project added"
   git push
   ```

   This is the single most valuable output of the rented session — it means you
   never have to redo the setup.

### Step E — Get an `.ipa` out of Xcode

The remote Mac can't reach your iPhone, so instead of "Run", you export an app
bundle and wrap it yourself.

1. In Xcode: set the run destination to **Any iOS Device (arm64)**, then
   **Product → Archive**.
2. In the Organizer window that opens: **Distribute App → Custom → Copy App**,
   and save to the Desktop. You get `Playa.app`. (Ad-hoc distribution also
   works, but "Copy App" avoids provisioning-profile hassle since Sideloadly
   re-signs the bundle anyway.)
3. In Terminal, wrap it as an `.ipa` — an `.ipa` is just a zip with the app
   inside a top-level `Payload/` directory:

   ```bash
   cd ~/Desktop
   mkdir -p Payload
   cp -R Playa.app Payload/
   zip -qry Playa.ipa Payload
   rm -rf Payload
   ls -lh Playa.ipa
   ```

### Step F — Move the `.ipa` back to Windows

Pick whichever is handy:

- **Through the repo** (consistent with Step A). Note `.ipa` is in the
  `.gitignore` above, so force-add it:

  ```bash
  cd ~/Documents/playa
  cp ~/Desktop/Playa.ipa .
  git add -f Playa.ipa
  git commit -m "Build artifact"
  git push
  ```

  Then on Windows: `git pull`. Delete it from the repo afterwards — binaries
  bloat git history, and §3 replaces this with proper CI artifacts.
- **MacinCloud's file portal / RDP redirected drive** — drag the file across.
- **A cloud drive** — upload from Safari on the Mac, download on Windows.

You can now shut the remote session down and stop the clock.

---

## 2. Installing on the iPhone from Windows

[**Sideloadly**](https://sideloadly.io/) (Windows) signs an `.ipa` with your own
Apple ID and installs it over USB. [AltServer/AltStore](https://altstore.io/) does
the same job; Sideloadly handles unsigned `.ipa` files more predictably, so start
there.

1. Install **iTunes** or **iCloud for Windows** from Apple's site — *not* the
   Microsoft Store version. Sideloadly needs the device drivers these bundle.
2. Install Sideloadly, plug in the iPhone, and trust the computer when prompted.
3. Drag `Playa.ipa` onto the Sideloadly window, enter your Apple ID, and click
   **Start**. Use an Apple ID you don't mind typing into a third-party tool — a
   secondary one is fine; it only needs to be a valid Apple ID, not a paid
   developer account.
4. On the iPhone: **Settings → General → VPN & Device Management →** trust the
   developer certificate. Then launch Playa.

**Signing lifetime:**

| Apple ID | App validity | Active sideloaded apps |
|---|---|---|
| Free | **7 days**, then re-run Sideloadly | 3 |
| Paid Developer ($99/yr) | **1 year** | unlimited |

Sideloadly's auto-refresh can re-sign on a schedule while the phone is on the
same network, which takes most of the sting out of the 7-day limit.

**The background-audio question — this is the important part.** Free-Apple-ID
signing cannot carry certain *restricted entitlements* (push notifications,
CarPlay, HealthKit, etc.). Background audio is **not** one of them:
`UIBackgroundModes` is an ordinary `Info.plist` key
(see [`Playa/App/Info-additions.plist`](Playa/App/Info-additions.plist)) that the
Background Modes capability writes into the built app. It travels inside the app
bundle and survives re-signing untouched.

So all three of your requirements work on a free-ID sideload:

- keeps playing when the phone locks — `UIBackgroundModes: [audio]` +
  `AVAudioSession.playback`
- lock-screen card on wake — `MPNowPlayingInfoCenter` via
  `Services/NowPlayingManager.swift`, a native surface with no entitlement
- real-time pitch shift — `AVAudioUnitTimePitch`, pure audio framework

---

## 3. Ongoing rebuilds with no Mac: GitHub Actions

Once the code compiles, a hosted macOS runner can rebuild it on every push and
hand you an unsigned `.ipa` to download. Sideloadly signs and installs it.

**Cost:** private repos on the Free plan include 2,000 Actions minutes/month, and
macOS minutes drain at a **10× multiplier** — so about **200 minutes of real
macOS build time per month**, free. A Playa build is a few minutes, so this is
effectively unlimited for personal use. Trigger it manually
(`workflow_dispatch`) rather than on every push if you want to be frugal.

Because there is no `.xcodeproj` in the repo — and a hand-made one committed from
Xcode carries absolute paths and personal signing settings — the clean approach
is [**XcodeGen**](https://github.com/yonaskolb/XcodeGen): commit a small
`project.yml` and let CI generate the project.

> The two files below are **reference snippets, not committed files**. Nothing in
> this repo is wired to CI yet. Create them only when you want CI for real:
> `project.yml` at the repo root, and
> `.github/workflows/build-ipa.yml`.

### `project.yml` (XcodeGen, repo root)

```yaml
name: Playa
options:
  bundleIdPrefix: com.yourname
  deploymentTarget:
    iOS: "17.0"
  createIntermediateGroups: true

packages:
  YouTubeKit:
    url: https://github.com/alexeichhorn/YouTubeKit
    branch: main          # or `from: "0.2.0"` to pin a release

targets:
  Playa:
    type: application
    platform: iOS
    sources:
      - path: Playa       # App/, Models/, Services/, Views/
    dependencies:
      - package: YouTubeKit
    info:
      path: Playa/Info.plist
      properties:
        CFBundleDisplayName: Playa
        UILaunchScreen: {}
        UISupportedInterfaceOrientations:
          - UIInterfaceOrientationPortrait
        # Background audio: the key the Background Modes capability writes.
        # Not a restricted entitlement — survives free-Apple-ID re-signing.
        UIBackgroundModes:
          - audio
        # Placeholder; the real key is injected at build time (see workflow).
        YOUTUBE_API_KEY: $(YOUTUBE_API_KEY)
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.yourname.playa
        MARKETING_VERSION: "1.0"
        CURRENT_PROJECT_VERSION: "1"
        SWIFT_VERSION: "5.9"
        TARGETED_DEVICE_FAMILY: "1"     # iPhone only
        DEVELOPMENT_TEAM: ""            # left empty; CI builds unsigned
```

### `.github/workflows/build-ipa.yml`

```yaml
name: Build unsigned IPA

on:
  workflow_dispatch:        # click "Run workflow" in the Actions tab
  push:
    branches: [ main ]

jobs:
  build:
    runs-on: macos-15       # Apple Silicon hosted runner
    timeout-minutes: 30

    steps:
      - uses: actions/checkout@v4

      - name: Show toolchain
        run: xcodebuild -version

      - name: Install XcodeGen
        run: brew install xcodegen

      - name: Generate Xcode project
        run: xcodegen generate

      - name: Resolve Swift packages
        run: xcodebuild -resolvePackageDependencies -project Playa.xcodeproj

      - name: Build (unsigned — Sideloadly signs it later)
        run: |
          xcodebuild \
            -project Playa.xcodeproj \
            -scheme Playa \
            -configuration Release \
            -sdk iphoneos \
            -derivedDataPath build \
            CODE_SIGNING_ALLOWED=NO \
            CODE_SIGNING_REQUIRED=NO \
            CODE_SIGN_IDENTITY="" \
            YOUTUBE_API_KEY="${{ secrets.YOUTUBE_API_KEY }}" \
            build

      - name: Package Payload/ -> .ipa
        run: |
          APP="build/Build/Products/Release-iphoneos/Playa.app"
          if [ ! -d "$APP" ]; then
            echo "Playa.app not found; contents of build products:"
            ls -R build/Build/Products || true
            exit 1
          fi
          mkdir -p Payload
          cp -R "$APP" Payload/
          zip -qry Playa-unsigned.ipa Payload
          rm -rf Payload
          ls -lh Playa-unsigned.ipa

      - uses: actions/upload-artifact@v4
        with:
          name: Playa-unsigned-ipa
          path: Playa-unsigned.ipa
          retention-days: 14
```

Add your API key once under **Settings → Secrets and variables → Actions → New
repository secret**, named `YOUTUBE_API_KEY`. Then the loop is: push → open the
**Actions** tab → download the `Playa-unsigned-ipa` artifact → unzip → drag the
`.ipa` into Sideloadly. No Mac, no cost.

If the runner's default Xcode is ever too old for iOS 17, pin it by adding
`sudo xcode-select -s /Applications/Xcode_16.4.app` as a step — check the
[runner image notes](https://github.com/actions/runner-images) for which versions
are installed.

---

## 4. Other options, briefly

- **Buy a used Apple Silicon Mac mini.** An M1 mini is the cheapest way to own
  the whole toolchain permanently, and it restores the two things remote Macs
  can't give you: Simulator and USB on-device debugging. Worth it the moment
  this stops being a one-off project.
- **Borrow a Mac for an afternoon.** Enough for §1 Step D, which is the only
  genuinely interactive part. Bring the repo URL and you're done in a sitting.
- **Hackintosh / OSX-KVM — not recommended.** Running macOS on non-Apple
  hardware violates the macOS software licence agreement, and in practice these
  setups break on updates, have flaky USB passthrough (exactly what you'd need
  for device install), and cost more hours than a few dollars of MacinCloud
  time. Skip it.

---

## 5. What you genuinely cannot do from Windows

| Not available | Consequence for Playa |
|---|---|
| **iOS Simulator** | No loss — background audio and the lock-screen card don't work in Simulator anyway. [README.md](README.md) already tells you to test on a real device. |
| **On-device debugging** (breakpoints, LLDB, Xcode console) | The real cost. Diagnosing a runtime bug means adding `print()` statements, rebuilding via CI, reinstalling, and reading behaviour rather than stepping through code. |
| **Instruments** (profiling, leaks, audio glitch tracing) | Matters only if you chase the buffering/latency work in [PLAN.md](PLAN.md) Phase 3. |
| **Crash log symbolication** | Raw crash reports from the phone are readable but not symbolized without the `.xcarchive` dSYMs — keep the archive from §1 Step E if you want them. |

The good news: **every check in [PLAN.md](PLAN.md) Phase 1 is a manual
on-device test** — lock the phone mid-song, wake it and press play/pause on the
lock-screen card, drag the pitch slider and listen, hammer next/next/next to
confirm no double-skip, take a phone call and confirm playback resumes. None of
that needs a debugger, and none of it could be verified on a Mac anyway. Your
iPhone plus your ears is the whole test rig.

---

## Quick reference

| Task | Where | Cost |
|---|---|---|
| First compile & fix pass | MacinCloud Pay-As-You-Go, RDP from Windows | ~$1/hr, 1–3 hrs |
| Every rebuild after that | GitHub Actions `macos-15` runner | $0 (free-tier minutes) |
| Install to iPhone | Sideloadly on Windows, USB | $0 |
| Re-sign cadence | Free Apple ID: every 7 days · Paid: yearly | $0 / $99 per year |
