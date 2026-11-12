# Playa — setup & run

A personal, sideloaded-only SwiftUI music player: streams audio resolved from
YouTube, keeps playing when the phone is locked, shows lock-screen/Control
Center transport controls, and has a draggable, tilted-photo artist wheel on
the home screen. Not intended for App Store distribution — see **Read this
first** below.

## Read this first: the YouTube constraint

There is no official Google/YouTube SDK for third-party apps that provides
background-playable, pitch-shiftable audio. The official `youtube-ios-player-helper`
renders a full video inside a hidden `WKWebView` — it pauses when the app is
backgrounded and doesn't expose raw audio, so it can satisfy neither the
lock-screen requirement nor the pitch-shift feature.

To get both, `YouTubeStreamService.swift` uses **YouTubeKit**
([alexeichhorn/YouTubeKit](https://github.com/alexeichhorn/YouTubeKit)), an
open-source client-side extractor — the same category of tool as yt-dlp or
NewPipe — that resolves the adaptive stream URLs YouTube's own web player
uses. That's how personal/hobbyist YouTube music clients on iOS are built
today, but it operates outside YouTube's Terms of Service (which prohibit
automated stream extraction), and stream URLs can occasionally break when
YouTube changes its player internals — the maintainers of YouTubeKit patch
this reasonably quickly. Search and metadata (title/artist/thumbnail/duration)
go through the **official** YouTube Data API v3 instead, which is fully
within terms.

Because this is a personal build you compile and sideload onto your own
phone with your own Apple ID, none of this goes through App Store review —
the guideline about not extracting third-party media only bites if you
distribute the app.

## Project layout

```
Playa/
  App/PlayaApp.swift            entry point, audio session bootstrap
  App/Info-additions.plist      what to add in Xcode's Info tab (see below)
  Models/Track.swift            Track / Artist / Playlist
  Services/
    YouTubeStreamService.swift  resolves a playable audio URL (YouTubeKit)
    YouTubeDataAPI.swift        official search + metadata (Data API v3)
    AudioEngineController.swift AVAudioEngine graph: pitch/speed/EQ, crossfade
    NowPlayingManager.swift     lock screen / Control Center integration
    DownloadCache.swift         stream cache + explicit offline downloads
    LibraryStore.swift          playlists, liked songs, recently played (local JSON)
  Views/
    RootTabView.swift           tab bar + persistent mini player
    HomeView.swift               "For you" + the artist wheel
    Components/ArtistWheelView.swift   the scrollable tilted-card wheel
    SearchView.swift, LibraryView.swift, QueueView.swift, SettingsView.swift
    NowPlayingView.swift        full player screen incl. pitch/speed sheet
```

## One-time Xcode setup

1. **Create the project.** In Xcode: File > New > Project > iOS > App. Name it
   `Playa`, interface: SwiftUI, language: Swift, minimum deployment target
   **iOS 17** (used for `ContentUnavailableView`, `.contentTransition`, the
   two-parameter `onChange`). Don't check "Use Core Data" or "Include Tests."

2. **Copy in the source.** Delete the template's `ContentView.swift` and
   `PlayaApp.swift`, then drag the `App/`, `Models/`, `Services/`, `Views/`
   folders from this delivery into the Xcode project navigator (check "Copy
   items if needed" and "Create groups").

3. **Add YouTubeKit via Swift Package Manager.**
   File > Add Package Dependencies… > paste
   `https://github.com/alexeichhorn/YouTubeKit` > Add Package.
   Check the version you get against the repo's current README — extraction
   method names shift occasionally between releases; if `YouTubeStreamService.swift`
   fails to compile, Xcode's quick-fix (⌘.) on the red error will usually show
   you the current equivalent method/property name.

4. **Enable background audio.** Select the Playa target > Signing &
   Capabilities > "+ Capability" > **Background Modes** > check **Audio,
   AirPlay, and Picture in Picture**. This is what keeps playback (and the
   lock screen widget) alive when the screen locks or you switch apps.

5. **Add your YouTube Data API key.** Get a free key from
   [Google Cloud Console](https://console.cloud.google.com/) (enable "YouTube
   Data API v3", no billing required for normal personal-use quota). Target >
   Info tab > add row `YOUTUBE_API_KEY` (String) with your key. Search won't
   work without this.

6. **Sign with your Apple ID.** Signing & Capabilities > Team > pick your
   personal team (a free Apple ID works). Xcode will auto-generate a
   development provisioning profile.

7. **Run on your iPhone**, not the simulator — background audio and lock
   screen behavior can't be verified in Simulator. Plug in your iPhone,
   select it as the run destination, hit Run. First launch: Settings >
   General > VPN & Device Management > trust your developer certificate.
   With a free Apple ID the app needs re-signing every 7 days (re-run from
   Xcode); a $99/year Apple Developer account extends that to a year.

## Verifying the three requirements

- **Plays while locked:** start a track, lock the phone. Audio should keep
  playing. If it stops, double check step 4 (Background Modes) actually got
  applied — check the target's `.entitlements`/Info for `UIBackgroundModes`.
- **Lock screen widget:** while a track is playing and the phone is locked,
  wake the screen — title/artist/art and play/pause/skip should appear
  automatically. This comes from `NowPlayingManager` + `MPNowPlayingInfoCenter`,
  not a custom widget target, so there's nothing extra to build for it.
- **Pitch shift:** Now Playing screen > tuning fork icon > Pitch slider.
  Moving it left lowers pitch in real time via `AVAudioUnitTimePitch`
  (range ±1200 cents = ±1 octave), independent of playback speed.

## Known gaps / next steps

- `AudioEngineController` downloads a track fully to a local cache file
  before playback starts (AVAudioEngine schedules from `AVAudioFile`, unlike
  `AVPlayer` it can't read an HTTP stream directly). For long tracks this
  means a short buffering pause instead of instant start — worth a loading
  spinner in `NowPlayingView` (there's an `isBuffering` published property
  ready to bind to).
- Queue view doesn't yet expose drag-to-reorder — `AudioEngineController.queue`
  would need to become `@Published` first.
- `DownloadsView` is a stub — wire it to enumerate the offline folder that
  `DownloadCache` already writes to.
- No CarPlay target yet; `MPNowPlayingInfoCenter` integration is what CarPlay
  would read from if you add one later.
