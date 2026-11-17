import SwiftUI

struct HomeView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioEngineController
    @State private var focusedArtist: Artist?

    /// Slideshow artists = artists you actually played, most recent first.
    /// Placeholder cards only appear before the first ever play.
    private var featuredArtists: [Artist] {
        library.recentArtists.isEmpty ? Artist.samplePlaceholders : library.recentArtists
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(greeting).font(.subheadline).foregroundStyle(.secondary)
                        Text("For you").font(.title2.weight(.semibold))
                    }
                    .padding(.horizontal)

                    ZStack {
                        RoundedRectangle(cornerRadius: 24).fill(Color.black)
                        ArtistWheelView(artists: featuredArtists, onFocusChange: { artist in
                            focusedArtist = artist
                        }, onPlayArtist: { artist in
                            playArtistMix(artist)
                        })
                        .padding(.vertical, 16)
                    }
                    .frame(height: 264)
                    .padding(.horizontal)

                    if !library.recentlyPlayed.isEmpty {
                        section(title: "Recently played", tracks: library.recentlyPlayed)
                    }
                    if !library.playlists.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Your playlists").font(.headline).padding(.horizontal)
                            ForEach(library.playlists) { playlist in
                                NavigationLink(value: playlist) {
                                    PlaylistRow(playlist: playlist, trackCount: playlist.trackIDs.count)
                                }
                                .padding(.horizontal)
                            }
                        }
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("Playa")
            .navigationDestination(for: Playlist.self) { playlist in
                PlaylistDetailView(playlist: playlist)
            }
        }
    }

    /// Builds and plays a random mix for an artist: your liked songs by them
    /// first, then songs you've played before, then fresh discoveries from
    /// search — each tier shuffled, deduped, capped at 30 tracks.
    private func playArtistMix(_ artist: Artist) {
        Task {
            var pool = library.tracks(for: artist)

            if pool.count < 12 {
                let discovered = (try? await YouTubeDataAPI.shared.search(query: "\(artist.name) songs")) ?? []
                let matching = discovered.filter {
                    $0.artistName.lowercased().contains(artist.name.lowercased())
                        || artist.name.lowercased().contains($0.artistName.lowercased())
                        || $0.artistID == artist.id
                }
                pool += matching.isEmpty ? discovered : matching
            }

            var seen: Set<String> = []
            pool = pool.filter { seen.insert($0.id).inserted }

            let liked = pool.filter { library.isLiked($0.id) }.shuffled()
            let rest = pool.filter { !library.isLiked($0.id) }.shuffled()
            let mix = Array((liked + rest).prefix(30))
            guard let first = mix.first else { return }
            player.setQueue(mix, startAt: 0)
            library.recordPlay(of: first)
        }
    }

    private func section(title: String, tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(tracks.prefix(12)) { track in
                        TrackTile(track: track) {
                            player.setQueue(tracks, startAt: tracks.firstIndex(of: track) ?? 0)
                            library.recordPlay(of: track)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case ..<12: return "Good morning"
        case ..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }
}

private struct TrackTile: View {
    let track: Track
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                AsyncImage(url: track.thumbnailURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color(.secondarySystemBackground)
                }
                // Compact square so Recently Played occupies less vertical
                // space, letting the For You cards dominate.
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text(track.title).font(.caption.weight(.medium)).lineLimit(1)
                Text(track.artistName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 84)
        }
        .buttonStyle(.plain)
    }
}

private struct PlaylistRow: View {
    let playlist: Playlist
    let trackCount: Int

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor.opacity(0.2))
                .frame(width: 52, height: 52)
                .overlay(Image(systemName: "music.note.list").foregroundStyle(Color.accentColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).font(.subheadline.weight(.medium))
                Text("\(trackCount) tracks").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

/// Sample data so HomeView / the wheel render something before you've searched
/// for real music. Delete once your library has real artists in it.
private extension Artist {
    static let samplePlaceholders: [Artist] = [
        Artist(id: "sample-1", name: "Aurora", thumbnailURL: nil, trackCount: 0),
        Artist(id: "sample-2", name: "Nova Reyes", thumbnailURL: nil, trackCount: 0),
        Artist(id: "sample-3", name: "Kilo West", thumbnailURL: nil, trackCount: 0),
        Artist(id: "sample-4", name: "Sable", thumbnailURL: nil, trackCount: 0),
        Artist(id: "sample-5", name: "Ochre", thumbnailURL: nil, trackCount: 0)
    ]
}
