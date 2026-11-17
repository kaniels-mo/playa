import Foundation
import YouTubeKit   // SPM: https://github.com/alexeichhorn/YouTubeKit

/// Resolves a playable, audio-only stream URL for a given YouTube video ID.
///
/// IMPORTANT — read before shipping this anywhere but your own phone:
/// YouTube's official iOS SDK (YouTube Player IFrame API wrapped in a WKWebView)
/// does not expose raw/background-playable audio, so it can't satisfy lock-screen
/// playback or feed AVAudioEngine for pitch shifting. There is no official Google
/// SDK for third-party background audio extraction. This service instead uses
/// YouTubeKit, an open-source client-side extractor (same category of tool as
/// yt-dlp/NewPipe) that resolves the adaptive stream URLs YouTube's own web
/// player uses. This is a personal, non-distributed build — running it only on
/// your own device — but note it still operates outside YouTube's Terms of
/// Service, which prohibit automated stream extraction. That's a policy risk you
/// are accepting, not a legal or technical blocker.
actor YouTubeStreamService {
    static let shared = YouTubeStreamService()

    enum StreamError: Error, LocalizedError {
        case noAudioStreamAvailable
        case resolutionFailed(Error)

        var errorDescription: String? {
            switch self {
            case .noAudioStreamAvailable:
                return "No playable audio stream found for this video."
            case .resolutionFailed(let underlying):
                return "Stream resolution failed: \(underlying.localizedDescription)"
            }
        }
    }

    enum AudioQuality: String {
        /// ~128 kbps m4a, closest to target — optimized for fast time-to-first-audio streaming.
        case fastStart
        /// Highest available m4a (typically ~256 kbps) or highest mp4 — used for
        /// fully-downloaded playlist offline files.
        case highest

        var snapshotKey: String { rawValue }
    }

    /// In-memory cache so we don't re-resolve the same video repeatedly in one session.
    /// Signed stream URLs expire after a few hours, so this is intentionally not persisted.
    /// Keyed by "\(videoID):\(quality.rawValue)" so fast and high don't collide.
    private var resolvedCache: [String: (url: URL, resolvedAt: Date)] = [:]
    private let cacheLifetime: TimeInterval = 60 * 30 // 30 min safety margin

    func resolveAudioURL(videoID: String, quality: AudioQuality = .fastStart) async throws -> URL {
        let key = "\(videoID):\(quality.snapshotKey)"
        if let cached = resolvedCache[key], Date().timeIntervalSince(cached.resolvedAt) < cacheLifetime {
            return cached.url
        }

        do {
            let youtube = YouTube(videoID: videoID, methods: [.local, .remote])
            let streams = try await youtube.streams

            let best: YouTubeKit.Stream
            switch quality {
            case .fastStart:
                // Audio-only m4a closest to 128 kbps. Playback waits for the FULL
                // file to download before the first sound, so the earlier
                // "highest bitrate" pick roughly doubled the wait for no audible
                // benefit on phone speakers. Fall back to a natively playable
                // combined MP4 (AAC decodes in AVAudioFile; WebM/Opus does not).
                let audioOnly = streams.filterAudioOnly().filter { $0.fileExtension == .m4a }
                let targetBitrate = 128_000
                guard let picked = audioOnly.min(by: {
                        abs(($0.bitrate ?? targetBitrate) - targetBitrate) < abs(($1.bitrate ?? targetBitrate) - targetBitrate)
                    })
                    ?? streams.filterVideoAndAudio()
                        .filter({ $0.isNativelyPlayable && $0.fileExtension == .mp4 })
                        .highestAudioBitrateStream()
                else {
                    throw StreamError.noAudioStreamAvailable
                }
                best = picked

            case .highest:
                // Highest natively-playable m4a. WebM/Opus may be higher bitrate
                // on YouTube but cannot be decoded by AVAudioFile, so we stay
                // with m4a ~256 kbps as the highest lossless-adjacent YouTube can offer.
                // Fall back to the largest mp4 v/a stream if no m4a exists.
                let audioOnly = streams.filterAudioOnly().filter { $0.fileExtension == .m4a }
                if !audioOnly.isEmpty {
                    // Use the max-bitrate m4a; if equal, prefer the one flagged highest
                    best = audioOnly.max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) })!
                } else if let mp4Best = streams.filterVideoAndAudio()
                    .filter({ $0.isNativelyPlayable && $0.fileExtension == .mp4 })
                    .max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }) {
                    best = mp4Best
                } else {
                    throw StreamError.noAudioStreamAvailable
                }
            }

            // Per YouTubeKit docs: with preroll ads YouTube may only serve the
            // stream after a short wait; requesting earlier fails with 403.
            try await best.waitUntilAvailable()

            resolvedCache[key] = (best.url, Date())
            return best.url
        } catch let error as StreamError {
            throw error
        } catch {
            throw StreamError.resolutionFailed(error)
        }
    }

    /// Convenience for the playlist offline path.
    func resolveHighestQualityAudioURL(videoID: String) async throws -> URL {
        try await resolveAudioURL(videoID: videoID, quality: .highest)
    }

    /// Fetches lightweight metadata (title, channel, thumbnail, duration) for a video.
    /// Uses the official YouTube Data API v3 — fully within YouTube's terms, since
    /// it only reads public metadata rather than extracting media streams.
    func fetchMetadata(videoID: String) async throws -> Track {
        try await YouTubeDataAPI.shared.fetchVideoMetadata(videoID: videoID)
    }
}

// NOTE: filterAudioOnly(), highestAudioBitrateStream(), fileExtension, and
// includesAudioTrack are all part of YouTubeKit's public API. If a future
// YouTubeKit release renames any of these, Xcode's quick-fix (Cmd+.) on the
// resulting error will show the current equivalent.
