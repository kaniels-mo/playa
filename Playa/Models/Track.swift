import Foundation

/// A single playable item resolved from a YouTube video.
struct Track: Identifiable, Codable, Equatable, Hashable {
    let id: String              // YouTube video ID, doubles as stable identity
    var title: String
    var artistName: String
    var artistID: String
    var thumbnailURL: URL?
    var duration: TimeInterval  // seconds, from video metadata (may be 0 until resolved)
    var addedAt: Date = Date()

    /// Local cache location if this track has been downloaded for offline playback.
    var isDownloaded: Bool = false

    var videoURL: URL {
        URL(string: "https://www.youtube.com/watch?v=\(id)")!
    }
}

struct Artist: Identifiable, Codable, Equatable, Hashable {
    let id: String               // YouTube channel ID (or a locally generated slug)
    var name: String
    var thumbnailURL: URL?
    var trackCount: Int = 0
}

struct Playlist: Identifiable, Codable, Equatable, Hashable {
    let id: UUID
    var name: String
    var trackIDs: [String] = []
    var createdAt: Date = Date()

    init(id: UUID = UUID(), name: String, trackIDs: [String] = []) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
    }
}
