import Foundation
import MediaPlayer
import AVFoundation
import UIKit

/// Drives the lock screen / Control Center "now playing" surface and background
/// audio session. This is what makes the transport controls and art show up
/// when the phone is locked — no custom widget needed, iOS renders it natively
/// via MPNowPlayingInfoCenter once the audio session category is configured
/// correctly and playback has actually started.
///
/// Required project setup (see README): enable "Background Modes" > "Audio,
/// AirPlay, and Picture in Picture" capability, and set the audio session
/// category before the first `play()` call (done in PlayaApp.init below).
final class NowPlayingManager {
    static let shared = NowPlayingManager()

    enum RemoteCommand {
        case play, pause, toggle, next, previous
        case seek(TimeInterval)
    }

    /// AudioEngineController assigns this to receive lock-screen/Control Center taps.
    var onRemoteCommand: ((RemoteCommand) -> Void)?

    private var artworkCache: [String: MPMediaItemArtwork] = [:]
    // Tokens returned by MPRemoteCommandCenter addTarget must be retained,
    // otherwise they are deallocated immediately and lock-screen commands stop
    // firing. Previously these return values were discarded, which caused
    // the pause/play buttons to appear unresponsive when locked.
    // Stored as AnyObject to be robust across iOS versions where the return
    // type is opaque.
    private var remoteTargets: [AnyObject] = []

    private init() {
        configureRemoteCommandCenter()
        observeActivation()
    }

    func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            // .playback keeps audio alive in background and exposes the Now
            // Playing surface. Include HFP + A2DP + CarAudio so AirPods
            // AVRCP play/pause (and lock-screen) stay attached; HFP alone
            // is the most common missing bit for AirPods not responding.
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.allowBluetooth, .allowBluetoothA2DP, .allowAirPlay]
            )
            try session.setActive(true, options: [.notifyOthersOnDeactivation])
        } catch {
            print("Playa: failed to configure audio session: \(error)")
        }
    }

    private func observeActivation() {
        // iOS can deactivate the session for phone calls/alarms. Re-activate on
        // foreground so the next lock-screen command isn't dropped.
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                // Ensure commands stay enabled after inactive periods.
                Self.shared.refreshCommandEnablement()
            }
        }
        // AirPods / Bluetooth route changes disable remote commands until
        // re-enabled. Also keeps AVRCP attached when headphones connect mid-song.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil, queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            // Re-enable always after a route change
            self.refreshCommandEnablement()
            // If we just moved to Bluetooth and are playing, keep Now Playing fresh
            DispatchQueue.main.async {
                self.refreshCommandEnablement()
            }
        }
        // AirPods double-tap / force-click is delivered as a silenced hint
        // on newer iOS — treat it as toggle so double-tap pauses/resumes.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.silenceSecondaryAudioHintNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.onRemoteCommand?(.toggle)
            }
        }
    }

    private func configureRemoteCommandCenter() {
        let center = MPRemoteCommandCenter.shared()
        // Explicitly enable every command. On some iOS versions commands
        // default to disabled after a fresh install if never explicitly
        // enabled, which leaves the lock-screen buttons greyed out.
        // AirPods use togglePlayPause for stem double-tap; enabling it
        // along with explicit play/pause keeps AVRCP reliable.
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        center.stopCommand.isEnabled = false

        // Retain each target token — discarding it releases the target.
        let playToken = center.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteCommand?(.play) }
            return .success
        } as AnyObject
        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteCommand?(.pause) }
            return .success
        } as AnyObject
        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteCommand?(.toggle) }
            return .success
        } as AnyObject
        let nextToken = center.nextTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteCommand?(.next) }
            return .success
        } as AnyObject
        let prevToken = center.previousTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteCommand?(.previous) }
            return .success
        } as AnyObject
        // AirPods use skipForward/skipBackward for triple/double-stem gestures on some firmware;
        // route them to next/prev so triple-tap skips.
        let skipFwdToken = center.skipForwardCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteCommand?(.next) }
            return .success
        } as AnyObject
        let skipBwdToken = center.skipBackwardCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.onRemoteCommand?(.previous) }
            return .success
        } as AnyObject
        let seekToken = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            DispatchQueue.main.async { self?.onRemoteCommand?(.seek(event.positionTime)) }
            return .success
        } as AnyObject
        remoteTargets = [playToken, pauseToken, toggleToken, nextToken, prevToken, skipFwdToken, skipBwdToken, seekToken]
    }

    func refreshCommandEnablement() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
    }

    /// Call immediately before starting playback so the lock screen has a
    /// fresh session even if iOS had deactivated it.
    /// Called on every play so AirPods AVRCP stays attached.
    func ensureSessionForPlayback() {
        do {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playback {
                try session.setCategory(
                    .playback,
                    mode: .default,
                    options: [.allowBluetooth, .allowBluetoothA2DP, .allowAirPlay]
                )
            }
            if !session.isOtherAudioPlaying {
                try session.setActive(true, options: [.notifyOthersOnDeactivation])
            }
        } catch {
            print("Playa: ensureSessionForPlayback failed: \(error)")
        }
        // AVRCP is tied to the Now Playing session — re-enable without
        // touching the current track info.
        refreshCommandEnablement()
    }

    /// Push current track/state to the lock screen. Call on every play/pause/seek
    /// and periodically (every ~0.5s) while playing so the scrub bar stays in sync.
    func update(track: Track?, isPlaying: Bool, currentTime: TimeInterval, duration: TimeInterval) {
        // Direct main-thread update — DispatchQueue.main.async caused the
        // lock-screen Play/Pause glyph to lag one step behind after an
        // AirPods/AVRCP pause (info was set after the remote returned).
        let needsUpdate = Thread.isMainThread
        let apply: () -> Void = { [weak self] in
            guard let self, let track else {
                MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
                return
            }
            var info: [String: Any] = [
                MPMediaItemPropertyTitle: track.title,
                MPMediaItemPropertyArtist: track.artistName,
                MPMediaItemPropertyPlaybackDuration: max(duration, 0),
                MPNowPlayingInfoPropertyElapsedPlaybackTime: max(currentTime, 0),
                MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
            ]

            if let cached = self.artworkCache[track.id] {
                info[MPMediaItemPropertyArtwork] = cached
            } else if let url = track.thumbnailURL {
                Task {
                    guard let (data, response) = try? await URLSession.shared.data(from: url) as (Data, URLResponse),
                          (response as? HTTPURLResponse)?.statusCode == 200,
                          let image = UIImage(data: data) else { return }
                    let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    await MainActor.run {
                        self.artworkCache[track.id] = artwork
                        var refreshed = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                        refreshed[MPMediaItemPropertyArtwork] = artwork
                        MPNowPlayingInfoCenter.default().nowPlayingInfo = refreshed
                    }
                }
            }

            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            // Ensure commands never silently disable after a background period.
            self.refreshCommandEnablement()
        }
        if needsUpdate {
            apply()
        } else {
            DispatchQueue.main.async { apply() }
        }
    }
}
