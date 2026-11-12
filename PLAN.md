# Playa — implementation plan (feed this to Claude Code plan mode)

Suggested kickoff prompt from the repo root:

> Read CLAUDE.md and PLAN.md, then plan and execute Phase 0. Ultrathink.

(Plan mode: Shift+Tab twice, or start with `claude --permission-mode plan`.
"Ultrathink" in the prompt triggers maximum thinking budget.)

## Phase 0 — Make it compile & run (do first, everything depends on it)

1. Create the Xcode project (iOS App, SwiftUI, iOS 17 min target, name
   `Playa`) or generate via XcodeGen. Pull in existing sources as groups.
2. Add SPM dep: https://github.com/alexeichhorn/YouTubeKit
3. Fix compile errors. Highest-risk file: `Services/YouTubeStreamService.swift`
   (YouTubeKit API surface — check the resolved version's README; the code
   assumes `streams.filterAudioOnly()`, `.highestAudioBitrateStream()`,
   `.fileExtension`, `.includesAudioTrack`).
4. Target > Signing & Capabilities: personal team + Background Modes > Audio.
5. Target > Info: add `YOUTUBE_API_KEY` (get from Google Cloud Console,
   enable YouTube Data API v3).
6. Run on a physical iPhone. Smoke test: search a song → tap → audio plays.

## Phase 1 — Verify the three core requirements on-device

1. Lock the phone mid-song: audio must continue.
2. Wake the locked screen: native now-playing card with art + working
   play/pause/skip (from NowPlayingManager; nothing extra to build).
3. Now Playing > tuning-fork sheet: pitch slider lowers pitch in real time,
   speed slider independent of pitch.
4. Regression checks for the race fixes already applied: rapid next/next/next
   must not double-skip; seeking must not jump tracks; a phone call must
   pause and resume playback cleanly.

## Phase 2 — Fill the stubs

1. QueueView: make AudioEngineController's queue @Published, add
   drag-to-reorder + swipe-to-remove + tap-to-jump.
2. DownloadsView: enumerate DownloadCache Downloads dir, join against
   LibraryStore.knownTracks, allow delete.
3. Bind `isBuffering` to a spinner in NowPlayingView + mini player.

## Phase 3 — Polish

1. Artist wheel: derive artists from LibraryStore history with real
   thumbnails; consider blur/motion styling to match the reference image.
2. Route-change handling (headphones unplugged → pause).
3. Progressive playback for long tracks (start playing while the download
   finishes — chunked AVAudioFile scheduling or AVPlayer fallback path
   without pitch when pitch == 0).
4. Persist pitch/speed/EQ/crossfade settings across launches (UserDefaults).
5. Optional: home-screen widget (WidgetKit) showing recently played;
   CarPlay audio app target.

## Verification checklist (end of each phase)

- Builds clean on device, no warnings introduced.
- Lock-screen playback + controls still work (regression-prone).
- Pitch shift audibly works at -300 cents.
- Kill app, relaunch: library/playlists/likes persisted.
