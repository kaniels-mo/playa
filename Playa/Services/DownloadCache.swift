import Foundation

/// Resolves a track to a local file URL, downloading and caching it first if
/// needed. AVAudioEngine needs a local file to schedule buffers from (it can't
/// read directly off an HTTP stream the way AVPlayer can), so every track is
/// fetched to disk before playback — this doubles as offline caching for free.
extension Notification.Name {
    static let downloadCacheDidUpdate = Notification.Name("downloadCacheDidUpdate")
}

actor DownloadCache {
    static let shared = DownloadCache()

    // Monotonic token so UI observers can refresh cached state when files
    // appear/disappear. Posted on the main actor via NotificationCenter.
    private var cacheVersion: UInt64 = 0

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

    private var inFlight: [String: Task<URL, Error>] = [:]
    // Tracks which cached files were downloaded at highest quality. Marker is a
    // tiny sidecar "<id>.hq" file; a low-quality .m4a without .hq means it was
    // the fast-start 128 kbps version and should be upgraded when a playlist
    // asks for highest quality.
    private var highestMarkers: Set<String> = []

    private func markerURL(for trackID: String) -> URL {
        cacheDirectory.appendingPathComponent("\(trackID).hq")
    }

    /// - parameter quality: .fastStart for streaming/background caching,
    ///   .highest for explicit playlist offline downloads. Playlist downloads
    ///   overwrite a fastStart file so offline playback is always the best
    ///   YouTube can provide.
    /// - parameter onProgress: download completion 0...1 when the total size
    ///   is known (chunked path); may never fire for small whole-file loads.
    func localFileURL(
        for track: Track,
        quality: YouTubeStreamService.AudioQuality = .fastStart,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        let cached = cacheDirectory.appendingPathComponent("\(track.id).m4a")
        let markerPath = markerURL(for: track.id).path

        if FileManager.default.fileExists(atPath: cached.path) {
            if quality == .highest, !highestMarkers.contains(track.id) && !FileManager.default.fileExists(atPath: markerPath) {
                // Existing file is fastStart quality — upgrade it to highest.
                // Evict the low-quality file so the redownload produces the
                // best available bitrate for this playlist offline entry.
            } else {
                return cached
            }
        }
        // Deduplicate by quality-aware key so a fastStart in-flight download
        // doesn't block the high-quality upgrade download.
        let flightKey = "\(track.id):\(quality.snapshotKey)"
        if let existing = inFlight[flightKey] {
            return try await existing.value
        }

        let task = Task<URL, Error> {
            let remoteURL: URL
            if quality == .highest {
                remoteURL = try await YouTubeStreamService.shared.resolveAudioURL(videoID: track.id, quality: .highest)
            } else {
                remoteURL = try await YouTubeStreamService.shared.resolveAudioURL(videoID: track.id, quality: .fastStart)
            }
            try await DownloadCache.shared.downloadFile(from: remoteURL, to: cached, onProgress: onProgress)
            if quality == .highest {
                // Mark as high-quality so future localFileURL(.highest) calls
                // don't redownload on every playlist add.
                try? "".write(toFile: markerPath, atomically: true, encoding: .utf8)
                highestMarkers.insert(track.id)
            }
            return cached
        }
        inFlight[flightKey] = task
        defer { inFlight[flightKey] = nil }
        let result = try await task.value
        cacheVersion += 1
        NotificationCenter.default.post(name: .downloadCacheDidUpdate, object: nil)
        return result
    }

    /// Playlist-specific entry point: always downloads at the highest
    /// natively-playable quality (~256 kbps m4a on YouTube, the closest
    /// to lossless achievable from that source). Overwrites a fastStart
    /// file if present.
    func localFileURLHighestQuality(for track: Track, onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
        try await localFileURL(for: track, quality: .highest, onProgress: onProgress)
    }

    /// The fully downloaded cache file for a track, if it exists. A non-nil
    /// result means the song can play through the engine (pitch available).
    func cachedFileURL(for track: Track) -> URL? {
        let cached = cacheDirectory.appendingPathComponent("\(track.id).m4a")
        return FileManager.default.fileExists(atPath: cached.path) ? cached : nil
    }

    /// YouTube IDs of every fully cached song (for Library > Cached songs).
    func cachedTrackIDs() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "m4a" }.map { $0.deletingPathExtension().lastPathComponent }
    }

    /// Removes a cached stream file (e.g. after it failed to decode, so the
    /// next play re-downloads instead of reusing a corrupt cached file).
    func evictCachedStream(for track: Track) {
        let cached = cacheDirectory.appendingPathComponent("\(track.id).m4a")
        try? FileManager.default.removeItem(at: cached)
        try? FileManager.default.removeItem(at: markerURL(for: track.id))
        highestMarkers.remove(track.id)
        cacheVersion += 1
        NotificationCenter.default.post(name: .downloadCacheDidUpdate, object: nil)
    }

    /// Returns true when a cached file is highest-quality (playlist offline);
    /// false when it is the fastStart 128 kbps version or missing.
    func isHighestQuality(trackID: String) -> Bool {
        highestMarkers.contains(trackID) || FileManager.default.fileExists(atPath: markerURL(for: trackID).path)
    }

    // MARK: - Size / offline introspection

    /// File size for a single cached track in bytes, or nil if not downloaded.
    func cachedFileSize(for trackID: String) -> Int64? {
        let url = cacheDirectory.appendingPathComponent("\(trackID).m4a")
        guard FileManager.default.fileExists(atPath: url.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return nil }
        return size.int64Value
    }

    /// Total size of all cached .m4a files in bytes.
    func totalCacheSize() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return 0 }
        return files.filter { $0.pathExtension == "m4a" }.reduce(Int64(0)) { partial, url in
            let vals = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return partial + Int64(vals)
        }
    }

    /// Number of files and total bytes for Settings display.
    func cacheStats() -> (fileCount: Int, totalBytes: Int64) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return (0, 0) }
        let m4a = files.filter { $0.pathExtension == "m4a" }
        let bytes = m4a.reduce(Int64(0)) { partial, url in
            let vals = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return partial + Int64(vals)
        }
        return (m4a.count, bytes)
    }

    /// Synchronous check usable from a View's onAppear — wraps the async actor
    /// hop with a lightweight file-exists test (same path as cachedFileURL).
    nonisolated func isDownloaded(trackID: String) -> Bool {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PlayaAudioCache", isDirectory: true)
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(trackID).m4a").path)
    }

    /// Cached file URLs for all downloaded tracks (for Settings / offline list).
    func allCachedFileURLs() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            .filter { $0.pathExtension == "m4a" }
    }

    /// Downloads a stream to disk, in parallel byte-range chunks when the
    /// server supports ranges. A single connection to the stream host is
    /// throttled hard enough that a whole song took minutes; parallel chunks
    /// plus the smaller ~128 kbps stream bring first-play down to seconds.
    /// The finished file stays in the stream cache on the phone, so later
    /// plays read it locally with no network.
    nonisolated func downloadFile(from url: URL, to destination: URL, onProgress: (@Sendable (Double) -> Void)? = nil) async throws {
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
        if rangeSupported && total >= 1_000_000 {
            // 8 parallel chunks ~ 2x faster on throttled hosts vs single stream.
            // Lower threshold brings chunked speed to shorter songs too.
            assembled = try await downloadInChunks(url: url, total: total, chunkCount: 8, onProgress: onProgress)
        } else {
            assembled = try await downloadWhole(url: url)
            onProgress?(1.0)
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

    private nonisolated func downloadInChunks(url: URL, total: Int64, chunkCount: Int, onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("playa-dl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let chunkSize = (total + Int64(chunkCount) - 1) / Int64(chunkCount)
        let parts: [(Int, URL)] = try await withThrowingTaskGroup(of: (Int, URL, Int64).self) { group in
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
                    return (index, partURL, end - start + 1)
                }
            }
            var collected: [(Int, URL)] = []
            var downloadedBytes: Int64 = 0
            for try await part in group {
                collected.append((part.0, part.1))
                downloadedBytes += part.2
                onProgress?(Double(downloadedBytes) / Double(total))
            }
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
        highestMarkers.removeAll()
        cacheVersion += 1
        NotificationCenter.default.post(name: .downloadCacheDidUpdate, object: nil)
    }
}
