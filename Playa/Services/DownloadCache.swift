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
            try await DownloadCache.shared.downloadFile(from: remoteURL, to: cached)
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

    /// Downloads a stream to disk, in parallel byte-range chunks when the
    /// server supports ranges. A single connection to the stream host is
    /// throttled hard enough that a whole song took minutes; parallel chunks
    /// plus the smaller ~128 kbps stream bring first-play down to seconds.
    /// The finished file stays in Caches/Downloads on the phone, so later
    /// plays (including locked/offline) read it locally with no network.
    nonisolated func downloadFile(from url: URL, to destination: URL) async throws {
        // Probe total size with a 1-byte range request.
        var probe = URLRequest(url: url)
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (_, probeResponse) = try await URLSession.shared.data(for: probe)
        let probeHTTP = probeResponse as? HTTPURLResponse
        if let code = probeHTTP?.statusCode, !(200...299).contains(code) {
            throw CacheError.httpStatus(code)
        }
        let total = probeHTTP
            .flatMap { $0.value(forHTTPHeaderField: "Content-Range") }
            .flatMap { $0.split(separator: "/").last }
            .flatMap { Int64($0) } ?? 0
        let rangeSupported = probeHTTP?.statusCode == 206 && total > 0

        let assembled: URL
        if rangeSupported && total >= 2_000_000 {
            assembled = try await downloadInChunks(url: url, total: total, chunkCount: 6)
        } else {
            assembled = try await downloadWhole(url: url)
        }

        let size = (try? FileManager.default.attributesOfItem(atPath: assembled.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: assembled)
            throw CacheError.emptyDownload
        }
        if rangeSupported && total > 0 && size != total {
            try? FileManager.default.removeItem(at: assembled)
            throw CacheError.downloadFailed
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: assembled, to: destination)
    }

    private nonisolated func downloadWhole(url: URL) async throws -> URL {
        // NOTE: URLSession.download does NOT throw on HTTP errors — a 403
        // returns an error-page body. Validate status before keeping it, or
        // the error page gets cached as ".m4a" and AVAudioFile fails later.
        let (tempURL, response) = try await URLSession.shared.download(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CacheError.httpStatus(http.statusCode)
        }
        return tempURL
    }

    private nonisolated func downloadInChunks(url: URL, total: Int64, chunkCount: Int) async throws -> URL {
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("playa-dl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let chunkSize = (total + Int64(chunkCount) - 1) / Int64(chunkCount)
        let parts: [(Int, URL)] = try await withThrowingTaskGroup(of: (Int, URL).self) { group in
            for index in 0..<chunkCount {
                let start = Int64(index) * chunkSize
                let end = min(start + chunkSize - 1, total - 1)
                group.addTask {
                    var request = URLRequest(url: url)
                    request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                    let (tempURL, response) = try await URLSession.shared.download(for: request)
                    if let http = response as? HTTPURLResponse, http.statusCode != 206 {
                        throw CacheError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? -1)
                    }
                    let partURL = workDir.appendingPathComponent("part-\(index)")
                    try? FileManager.default.removeItem(at: partURL)
                    try FileManager.default.moveItem(at: tempURL, to: partURL)
                    return (index, partURL)
                }
            }
            var collected: [(Int, URL)] = []
            for try await part in group { collected.append(part) }
            return collected.sorted { $0.0 < $1.0 }
        }

        let assembled = workDir.appendingPathComponent("assembled")
        FileManager.default.createFile(atPath: assembled.path, contents: nil)
        let handle = try FileHandle(forWritingTo: assembled)
        for (_, partURL) in parts {
            try handle.write(contentsOf: Data(contentsOf: partURL))
        }
        try handle.close()
        // Move out of workDir before the deferred cleanup deletes it.
        let result = FileManager.default.temporaryDirectory
            .appendingPathComponent("playa-file-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: assembled, to: result)
        return result
    }

    /// Clears the transient stream cache (not explicit offline downloads). Wire
    /// this to a "Free up space" button in Settings.
    func clearStreamCache() {
        if let files = try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) {
            files.forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }
}
