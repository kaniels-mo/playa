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
                    NavigationLink(value: LibraryDestination.cached) {
                        Label("Cached songs", systemImage: "internaldrive.fill")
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
                case .cached: CachedSongsView()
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
    case liked, cached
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
            if !tracks.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Button {
                            player.setQueue(tracks, startAt: 0)
                            if let first = tracks.first { library.recordPlay(of: first) }
                        } label: {
                            Label("Play All", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            let shuffled = tracks.shuffled()
                            player.setQueue(shuffled, startAt: 0)
                            if let first = shuffled.first { library.recordPlay(of: first) }
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    .listRowBackground(Color.clear)
                }
            }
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

/// Songs whose audio file is fully downloaded in the local cache. These play
/// through the engine, so pitch shifting works on them (streaming songs
/// can't). A song lands here after it has been played once (background
/// caching) — reload by leaving and re-entering this screen.
struct CachedSongsView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioEngineController
    @State private var tracks: [Track] = []

    var body: some View {
        Group {
            if tracks.isEmpty {
                ContentUnavailableView(
                    "No cached songs yet",
                    systemImage: "internaldrive",
                    description: Text("Play a song and it will be saved here for pitch playback.")
                )
            } else {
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
                            Spacer()
                            Image(systemName: "tuningfork").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            player.setQueue(tracks, startAt: tracks.firstIndex(of: track) ?? 0, forceEngine: true)
                            library.recordPlay(of: track)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Cached songs")
        .task { await reload() }
    }

    private func reload() async {
        let ids = await DownloadCache.shared.cachedTrackIDs()
        let idSet = Set(ids)
        // Most recently played first, then any other known cached tracks.
        var ordered = library.recentlyPlayed.filter { idSet.contains($0.id) }
        let recentIDs = Set(ordered.map(\.id))
        ordered += library.knownTracks.values
            .filter { idSet.contains($0.id) && !recentIDs.contains($0.id) }
            .sorted { $0.title < $1.title }
        tracks = ordered
    }
}


