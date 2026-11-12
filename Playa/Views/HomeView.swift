import SwiftUI

struct HomeView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var webPlayer: YouTubePlayerController
    @State private var focusedArtist: Artist?

    /// TODO: replace with artists derived from search/library history once you've
    /// used the app for a bit — seeded here so the wheel has something to show.
    private var featuredArtists: [Artist] {
        Array(library.knownArtists.values).isEmpty
            ? Artist.samplePlaceholders
            : Array(library.knownArtists.values).sorted { $0.name < $1.name }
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
                        RoundedRectangle(cornerRadius: 22).fill(Color.black)
                        ArtistWheelView(artists: featuredArtists) { artist in
                            focusedArtist = artist
                        }
                        .padding(.vertical, 12)
                    }
                    .frame(height: 220)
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

    private func section(title: String, tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(tracks.prefix(12)) { track in
                        TrackTile(track: track) {
                            webPlayer.playQueue(tracks, startAt: tracks.firstIndex(of: track) ?? 0)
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
            VStack(alignment: .leading, spacing: 6) {
                AsyncImage(url: track.thumbnailURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color(.secondarySystemBackground)
                }
                .frame(width: 128, height: 128)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                Text(track.title).font(.caption.weight(.medium)).lineLimit(1)
                Text(track.artistName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 128)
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
