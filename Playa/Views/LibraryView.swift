import SwiftUI

struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioEngineController
    @State private var isCreatingPlaylist = false
    @State private var newPlaylistName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink(value: LibraryDestination.liked) {
                        Label("Liked songs", systemImage: "heart.fill")
                            .foregroundStyle(.pink)
                    }
                }
                Section("Playlists") {
                    ForEach(library.playlists) { playlist in
                        NavigationLink(value: LibraryDestination.playlist(playlist)) {
                            Text(playlist.name)
                        }
                    }
                    .onDelete { indices in
                        indices.map { library.playlists[$0].id }.forEach(library.deletePlaylist)
                    }
                    Button("New playlist", systemImage: "plus") { isCreatingPlaylist = true }
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: LibraryDestination.self) { destination in
                switch destination {
                case .liked: PlaylistDetailView(title: "Liked songs", tracks: library.likedTracks)
                case .playlist(let playlist): PlaylistDetailView(playlist: playlist)
                }
            }
            .alert("New playlist", isPresented: $isCreatingPlaylist) {
                TextField("Name", text: $newPlaylistName)
                Button("Cancel", role: .cancel) { newPlaylistName = "" }
                Button("Create") {
                    guard !newPlaylistName.isEmpty else { return }
                    library.createPlaylist(named: newPlaylistName)
                    newPlaylistName = ""
                }
            }
        }
    }
}

private enum LibraryDestination: Hashable {
    case liked
    case playlist(Playlist)
}

struct PlaylistDetailView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioEngineController

    var playlist: Playlist?
    var title: String?
    var explicitTracks: [Track]?

    init(playlist: Playlist) {
        self.playlist = playlist
        self.title = nil
        self.explicitTracks = nil
    }

    init(title: String, tracks: [Track]) {
        self.playlist = nil
        self.title = title
        self.explicitTracks = tracks
    }

    private var tracks: [Track] {
        if let explicitTracks { return explicitTracks }
        if let playlist { return library.tracks(in: playlist) }
        return []
    }

    var body: some View {
        List {
            ForEach(tracks) { track in
                HStack(spacing: 12) {
                    AsyncImage(url: track.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: {
                        Color(.secondarySystemBackground)
                    }
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).lineLimit(1)
                        Text(track.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    player.setQueue(tracks, startAt: tracks.firstIndex(of: track) ?? 0)
                    library.recordPlay(of: track)
                }
            }
        }
        .navigationTitle(title ?? playlist?.name ?? "Playlist")
    }
}


