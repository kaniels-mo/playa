import Foundation

/// Resolves a track to a local file URL, downloading and caching it first if
/// needed. AVAudioEngine needs a local file to schedule buffers from (it can't
/// read directly off an HTTP stream the way AVPlayer can), so every track is
/// fetched to disk before playback — this doubles as offline caching for free.
actor DownloadCache {
    static let shared = DownloadCache()

    enum CacheError: Error, LocalizedError {
        case downloadFailed
        case httpStatus(Int)
        case emptyDownload

        var errorDescription: String? {
            switch self {
            case .downloadFailed: return "Download failed."
            case .httpStatus(let code): return "Download failed with HTTP \(code) (stream URL rejected or expired)."
            case .emptyDownload: return "Downloaded file was empty."
            }
        }
    }

    private let cacheDirectory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PlayaAudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Explicit offline downloads live in Documents so they survive cache eviction
    /// and iOS "Offload App" cleanup; streamed-and-forgotten tracks live in Caches.
    private let downloadsDirectory: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private var inFlight: [String: Task<URL, Error>] = [:]

    func localFileURL(for track: Track) async throws -> URL {
        if let downloaded = downloadsDirectory.appendingPathComponent("\(track.id).m4a") as URL?,
           FileManager.default.fileExists(atPath: downloaded.path) {
            return downloaded
        }
        let cached = cacheDirectory.appendingPathComponent("\(track.id).m4a")
        if FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        if let existing = inFlight[track.id] {
            return try await existing.value
        }

        let task = Task<URL, Error> {
            let remoteURL = try await YouTubeStreamService.shared.resolveAudioURL(videoID: track.id)
            // NOTE: URLSession.download does NOT throw on HTTP errors — a 403
            // returns an error-page body. Validate status before saving, or the
            // error page gets cached as ".m4a" and AVAudioFile fails later.
            let (tempURL, response) = try await URLSession.shared.download(from: remoteURL)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw CacheError.httpStatus(http.statusCode)
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            guard size > 0 else { throw CacheError.emptyDownload }
            try? FileManager.default.removeItem(at: cached)
            try FileManager.default.moveItem(at: tempURL, to: cached)
            return cached
        }
        inFlight[track.id] = task
        defer { inFlight[track.id] = nil }
        return try await task.value
    }

    /// Explicitly saves a track for offline listening (moves/copies it into the
    /// non-evictable Downloads folder). Call from the "Download" action in the UI.
    func downloadForOffline(_ track: Track) async throws {
        let source = try await localFileURL(for: track)
        let destination = downloadsDirectory.appendingPathComponent("\(track.id).m4a")
        guard source != destination else { return }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// Removes a cached stream file (e.g. after it failed to decode, so the
    /// next play re-downloads instead of reusing a corrupt cached file).
    func evictCachedStream(for track: Track) {
        let cached = cacheDirectory.appendingPathComponent("\(track.id).m4a")
        try? FileManager.default.removeItem(at: cached)
    }

    func removeOfflineDownload(_ track: Track) {
        let destination = downloadsDirectory.appendingPathComponent("\(track.id).m4a")
        try? FileManager.default.removeItem(at: destination)
    }

    func isDownloadedOffline(_ track: Track) -> Bool {
        FileManager.default.fileExists(atPath: downloadsDirectory.appendingPathComponent("\(track.id).m4a").path)
    }

    /// Clears the transient stream cache (not explicit offline downloads). Wire
    /// this to a "Free up space" button in Settings.
    func clearStreamCache() {
        if let files = try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) {
            files.forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }
}
