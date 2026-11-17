import Foundation
import Combine

/// Local-only persistence for playlists, liked songs, recently played, and
/// sleep timer/pitch defaults. Plain JSON on disk — no account/sync layer,
/// since this build is scoped to a single device.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var likedTrackIDs: Set<String> = []
    @Published private(set) var recentlyPlayed: [Track] = []
    @Published private(set) var knownTracks: [String: Track] = [:]  // id -> Track, so playlists can render without refetching
    @Published private(set) var knownArtists: [String: Artist] = [:]

    private let fileURL: URL = {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("library.json")
    }()

    private struct Snapshot: Codable {
        var playlists: [Playlist]
        var likedTrackIDs: Set<String>
        var recentlyPlayed: [Track]
        var knownTracks: [String: Track]
        var knownArtists: [String: Artist]
    }

    private init() { load() }

    // MARK: - Playlists

    func createPlaylist(named name: String) {
        playlists.append(Playlist(name: name))
        save()
    }

    func add(track: Track, to playlistID: UUID) {
        remember(track)
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        if !playlists[index].trackIDs.contains(track.id) {
            playlists[index].trackIDs.append(track.id)
            save()
        }
        ensurePlaylistFullyCached(playlistID)
    }

    /// Background-downloads every song in the playlist at **highest** quality
    /// so offline playback is the best YouTube can provide (~256 kbps m4a,
    /// the highest natively-decodable from that source). Sequential to avoid
    /// saturating the connection. If a low-quality fastStart file already
    /// exists, it is upgraded to highest.
    private func ensurePlaylistFullyCached(_ playlistID: UUID) {
        guard let playlist = playlists.first(where: { $0.id == playlistID }) else { return }
        let songs = tracks(in: playlist)
        Task {
            for song in songs {
                let cached = await DownloadCache.shared.cachedFileURL(for: song)
                let isHQ = await DownloadCache.shared.isHighestQuality(trackID: song.id)
                // If the file exists and is already high-quality, skip.
                // If it exists but is fastStart, or is missing, download high.
                if cached == nil || !isHQ {
                    _ = try? await DownloadCache.shared.localFileURLHighestQuality(for: song)
                }
            }
        }
    }

    func remove(trackID: String, from playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].trackIDs.removeAll { $0 == trackID }
        save()
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        save()
    }

    // MARK: - Liked songs

    func toggleLiked(_ track: Track) {
        remember(track)
        if likedTrackIDs.contains(track.id) {
            likedTrackIDs.remove(track.id)
        } else {
            likedTrackIDs.insert(track.id)
        }
        save()
    }

    func isLiked(_ trackID: String) -> Bool { likedTrackIDs.contains(trackID) }

    var likedTracks: [Track] { likedTrackIDs.compactMap { knownTracks[$0] } }

    // MARK: - Recently played

    func recordPlay(of track: Track) {
        remember(track)
        recentlyPlayed.removeAll { $0.id == track.id }
        recentlyPlayed.insert(track, at: 0)
        if recentlyPlayed.count > 50 { recentlyPlayed.removeLast() }
        save()
    }

    /// Artists ordered by most recent play, derived from recentlyPlayed so
    /// the home slideshow reflects real listening history (including plays
    /// recorded before this derivation existed). One entry per artist, with
    /// that artist's track count across known tracks.
    var recentArtists: [Artist] {
        var counts: [String: Int] = [:]
        for track in knownTracks.values {
            counts[track.artistID, default: 0] += 1
        }
        var seen: Set<String> = []
        var result: [Artist] = []
        for track in recentlyPlayed {
            let key = track.artistID.isEmpty ? track.artistName : track.artistID
            guard seen.insert(key).inserted else { continue }
            result.append(Artist(
                id: key,
                name: track.artistName,
                thumbnailURL: track.thumbnailURL,
                trackCount: counts[track.artistID] ?? 1
            ))
        }
        return result
    }

    // MARK: - Lookup helpers

    func remember(_ track: Track) {
        knownTracks[track.id] = track
        // Keep knownArtists in sync: previously nothing ever populated it,
        // so the home wheel always fell back to placeholder artists.
        let key = track.artistID.isEmpty ? track.artistName : track.artistID
        var artist = knownArtists[key] ?? Artist(id: key, name: track.artistName, thumbnailURL: track.thumbnailURL, trackCount: 0)
        artist.name = track.artistName
        if artist.thumbnailURL == nil { artist.thumbnailURL = track.thumbnailURL }
        artist.trackCount = knownTracks.values.filter { $0.artistID == track.artistID }.count
        knownArtists[key] = artist
    }
    func remember(_ artist: Artist) { knownArtists[artist.id] = artist }

    func tracks(in playlist: Playlist) -> [Track] { playlist.trackIDs.compactMap { knownTracks[$0] } }

    /// Every known track by an artist (recently played + remembered), deduped,
    /// most recently played first. Seed pool for artist mixes.
    func tracks(for artist: Artist) -> [Track] {
        func matches(_ track: Track) -> Bool {
            track.artistID == artist.id || track.artistName.lowercased() == artist.name.lowercased()
        }
        var seen: Set<String> = []
        var result: [Track] = []
        for track in recentlyPlayed + knownTracks.values.sorted { $0.title < $1.title } where matches(track) {
            if seen.insert(track.id).inserted { result.append(track) }
        }
        return result
    }

    // MARK: - Persistence

    private func save() {
        let snapshot = Snapshot(
            playlists: playlists, likedTrackIDs: likedTrackIDs,
            recentlyPlayed: recentlyPlayed, knownTracks: knownTracks, knownArtists: knownArtists
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        playlists = snapshot.playlists
        likedTrackIDs = snapshot.likedTrackIDs
        recentlyPlayed = snapshot.recentlyPlayed
        knownTracks = snapshot.knownTracks
        knownArtists = snapshot.knownArtists
    }
}
