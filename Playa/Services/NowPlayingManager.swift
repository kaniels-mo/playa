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

    private init() {
        configureRemoteCommandCenter()
    }

    func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("Playa: failed to configure audio session: \(error)")
        }
    }

    private func configureRemoteCommandCenter() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?(.play); return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?(.pause); return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?(.toggle); return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?(.next); return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.onRemoteCommand?(.previous); return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.onRemoteCommand?(.seek(event.positionTime))
            return .success
        }
    }

    /// Push current track/state to the lock screen. Call on every play/pause/seek
    /// and periodically (every ~0.5s) while playing so the scrub bar stays in sync.
    func update(track: Track?, isPlaying: Bool, currentTime: TimeInterval, duration: TimeInterval) {
        guard let track else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistName,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]

        if let cached = artworkCache[track.id] {
            info[MPMediaItemPropertyArtwork] = cached
        } else if let url = track.thumbnailURL {
            Task {
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      let image = UIImage(data: data) else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.artworkCache[track.id] = artwork
                var refreshed = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                refreshed[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = refreshed
            }
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
