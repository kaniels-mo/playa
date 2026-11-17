import SwiftUI
import Combine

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
    @State private var downloadedIDs: Set<String> = []
    @State private var confirmDeleteAllCached = false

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

    private var downloadedCount: Int { tracks.filter { downloadedIDs.contains($0.id) }.count }

    var body: some View {
        List {
            if !tracks.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        Button {
                            player.setQueue(tracks, startAt: 0)
                            if let first = tracks.first { library.recordPlay(of: first) }
                        } label: {
                            Label("Play All", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)

                        Button {
                            let shuffled = tracks.shuffled()
                            player.setQueue(shuffled, startAt: 0)
                            if let first = shuffled.first { library.recordPlay(of: first) }
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 4)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)

                    // Offline summary: shows how many songs in this playlist are already cached
                    HStack(spacing: 6) {
                        Image(systemName: downloadedCount > 0 ? "cloud.and.arrow.down" : "cloud")
                            .font(.caption)
                            .foregroundStyle(downloadedCount > 0 ? .green : .secondary)
                        Text(downloadedCount == 0
                            ? "No songs downloaded yet — play one to cache it for offline use"
                            : "\(downloadedCount) of \(tracks.count) downloaded for offline")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if downloadedCount > 0 {
                            Text("\(downloadedCount) offline")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.green)
                        }
                    }

                    if downloadedCount > 0 {
                        Button {
                            confirmDeleteAllCached = true
                        } label: {
                            Label("Delete all downloaded in playlist", systemImage: "trash")
                                .font(.caption)
                        }
                        .foregroundStyle(.red)
                    }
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
                        HStack(spacing: 4) {
                            Text(track.title).lineLimit(1)
                        }
                        HStack(spacing: 4) {
                            Text(track.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()

                    // Download state — green arrow in circle = fully downloaded,
                    // greyed circle = not downloaded. Positioned beside each
                    // row as requested.
                    downloadedBadge(for: track.id)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    player.setQueue(tracks, startAt: tracks.firstIndex(of: track) ?? 0)
                    library.recordPlay(of: track)
                }
                // Swipe actions: delete cached + remove from playlist
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if downloadedIDs.contains(track.id) {
                        Button(role: .destructive) {
                            Task { await deleteCached(for: track) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .tint(.orange)
                    }
                    if playlist != nil {
                        Button(role: .destructive) {
                            if let pid = playlist?.id {
                                library.remove(trackID: track.id, from: pid)
                            }
                        } label: {
                            Label("Remove", systemImage: "xmark")
                        }
                    }
                }
                .contextMenu {
                    downloadContextMenu(for: track)
                }
            }
            .onDelete { indices in
                // When a swipe-delete (x) is used on the List, surface it as
                // remove-from-playlist (deleting the membership, not the file).
                if let pid = playlist?.id {
                    for idx in indices {
                        let t = tracks[idx]
                        library.remove(trackID: t.id, from: pid)
                    }
                }
            }
        }
        .navigationTitle(title ?? playlist?.name ?? "Playlist")
        .task {
            await refreshDownloaded()
        }
        .onReceive(NotificationCenter.default.publisher(for: .downloadCacheDidUpdate)) { _ in
            Task { await refreshDownloaded() }
        }
        .confirmationDialog("Delete all downloaded songs?", isPresented: $confirmDeleteAllCached, titleVisibility: .visible) {
            Button("Delete \(downloadedCount) files", role: .destructive) {
                Task { await deleteAllCachedInPlaylist() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the .m4a files from the cache. The songs stay in the playlist.")
        }
    }

    // MARK: - Downloaded badge

    private func downloadedBadge(for trackID: String) -> some View {
        Group {
            if downloadedIDs.contains(trackID) {
                // Green arrow inside a filled circle = fully downloaded
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityLabel("Downloaded")
            } else {
                // Greyed-out arrow circle = not downloaded
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary.opacity(0.45))
                    .accessibilityLabel("Not downloaded")
            }
        }
    }

    private func downloadContextMenu(for track: Track) -> some View {
        Group {
            if downloadedIDs.contains(track.id) {
                Button(role: .destructive) {
                    Task { await deleteCached(for: track) }
                } label: {
                    Label("Delete downloaded file", systemImage: "trash")
                }
            } else {
                Button {
                    Task { _ = try? await DownloadCache.shared.localFileURL(for: track) }
                } label: {
                    Label("Download for offline", systemImage: "arrow.down.circle")
                }
            }
            if playlist != nil {
                Divider()
                Button(role: .destructive) {
                    if let pid = playlist?.id {
                        library.remove(trackID: track.id, from: pid)
                    }
                } label: {
                    Label("Remove from playlist", systemImage: "xmark.circle")
                }
            }
        }
    }

    // MARK: - Cache deletion

    private func deleteCached(for track: Track) async {
        await DownloadCache.shared.evictCachedStream(for: track)
    }

    private func deleteAllCachedInPlaylist() async {
        for track in tracks where downloadedIDs.contains(track.id) {
            await DownloadCache.shared.evictCachedStream(for: track)
        }
    }

    private func refreshDownloaded() async {
        let ids = await DownloadCache.shared.cachedTrackIDs()
        await MainActor.run {
            downloadedIDs = Set(ids)
        }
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
    @State private var didLoad = false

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
                            // All rows here are downloaded — show green badge
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.green)
                            Image(systemName: "tuningfork").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            player.setQueue(tracks, startAt: tracks.firstIndex(of: track) ?? 0, forceEngine: true)
                            library.recordPlay(of: track)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                Task {
                                    await DownloadCache.shared.evictCachedStream(for: track)
                                    await reload()
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.orange)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                Task {
                                    await DownloadCache.shared.evictCachedStream(for: track)
                                    await reload()
                                }
                            } label: {
                                Label("Delete downloaded file", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { indices in
                        Task {
                            for idx in indices {
                                let t = tracks[idx]
                                await DownloadCache.shared.evictCachedStream(for: t)
                            }
                            await reload()
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Cached songs")
        .task { await reload(); didLoad = true }
        .onReceive(NotificationCenter.default.publisher(for: .downloadCacheDidUpdate)) { _ in
            Task { await reload() }
        }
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
        await MainActor.run {
            tracks = ordered
        }
    }
}


