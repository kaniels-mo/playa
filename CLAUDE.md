# Playa — Claude Code project context

Personal-use iOS music player (SwiftUI, iOS 17+). Streams audio resolved from
YouTube, plays while the phone is locked, shows native lock-screen transport
controls, real-time pitch shifting, and a tilted-card "artist wheel" on Home.
Sideload-only — never intended for App Store submission (stream extraction via
YouTubeKit is outside YouTube ToS; acceptable risk accepted by the owner for a
single personal device).

## Current state

All source is written but has NEVER been compiled — it was authored outside
Xcode. Expect a first pass of fixing compiler errors before anything runs.
There is no .xcodeproj yet; the owner must create one (see README.md
"One-time Xcode setup") or you can generate one with XcodeGen/tuist if asked.

## Build & run

- No CLI build until an Xcode project exists. After it does:
  `xcodebuild -scheme Playa -destination 'generic/platform=iOS' build`
- Background audio and lock-screen behavior only verifiable on a physical
  iPhone, not the Simulator.
- Dependency: YouTubeKit via SPM — https://github.com/alexeichhorn/YouTubeKit
- Search requires a YouTube Data API v3 key in target Info as `YOUTUBE_API_KEY`.
- Capability required: Background Modes > Audio (writes UIBackgroundModes=audio).

## Architecture (all under Playa/)

- `App/PlayaApp.swift` — entry; configures AVAudioSession before first play.
- `Models/Track.swift` — Track / Artist / Playlist (Codable structs).
- `Services/AudioEngineController.swift` — THE core. AVAudioEngine graph with
  two parallel chains (player → AVAudioUnitTimePitch → AVAudioUnitEQ → mixer)
  for crossfade. Pitch feature = `pitchCents` (±1200). Uses a
  `playbackGeneration` token because AVAudioPlayerNode completion handlers
  fire on stop() as well as natural end — do not remove generation checks.
  `seekOffset` compensates for playerTime resetting after seek.
- `Services/YouTubeStreamService.swift` — resolves audio URL via YouTubeKit
  (`filterAudioOnly().highestAudioBitrateStream()`). If YouTubeKit's API
  surface changed since writing, fix names against the package README.
- `Services/YouTubeDataAPI.swift` — official Data API v3 search/metadata.
- `Services/NowPlayingManager.swift` — MPNowPlayingInfoCenter +
  MPRemoteCommandCenter; this IS the "lock screen widget" (native surface).
- `Services/DownloadCache.swift` — full-download-then-play (AVAudioFile can't
  stream HTTP); doubles as offline cache. Caches/ = evictable, Documents/
  Downloads/ = explicit offline.
- `Services/LibraryStore.swift` — JSON persistence (playlists/likes/recents).
- `Views/` — RootTabView (tabs + mini player), HomeView (artist wheel),
  Components/ArtistWheelView.swift (drag gesture + per-card jitter transform),
  SearchView, LibraryView, NowPlayingView (pitch sheet), QueueView (stub),
  SettingsView (EQ, crossfade, sleep timer).

## Known gaps / TODO (see PLAN.md for phased plan)

1. Compile pass — code has never been built; fix errors, especially
   YouTubeKit API surface in YouTubeStreamService.
2. QueueView is a stub; queue in AudioEngineController is private (not
   @Published) so no reorder UI yet.
3. DownloadsView is a stub — should enumerate DownloadCache's Downloads dir.
4. Full-download-before-play means long buffering on long tracks; consider
   progressive download or AVPlayer+MTAudioProcessingTap alternative later.
5. No route-change handling (unplugging headphones should pause).
6. HomeView seeds placeholder artists; wheel needs real thumbnails from
   library history to look like the reference design.
7. NowPlayingView doesn't surface `isBuffering` (spinner needed).

## Conventions

- Swift concurrency (async/await, actors) throughout; UI state on @MainActor.
- No third-party deps other than YouTubeKit. Keep it that way unless asked.
- All persistence is local JSON/files — no CloudKit/CoreData/accounts.
