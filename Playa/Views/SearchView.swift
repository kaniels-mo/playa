import SwiftUI

struct SearchView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var webPlayer: YouTubePlayerController

    @State private var query = ""
    @State private var results: [Track] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.secondary).font(.footnote)
                }
                ForEach(results) { track in
                    SearchResultRow(track: track) {
                        library.remember(track)
                        webPlayer.playQueue(results, startAt: results.firstIndex(of: track) ?? 0)
                        library.recordPlay(of: track)
                    } onAddToPlaylist: { playlistID in
                        library.add(track: track, to: playlistID)
                    } onDownload: {
                        Task { try? await DownloadCache.shared.downloadForOffline(track) }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Search songs or artists")
            .onSubmit(of: .search) { runSearch() }
            .overlay {
                if isSearching { ProgressView() }
                else if results.isEmpty && !query.isEmpty { ContentUnavailableView.search }
            }
            .navigationTitle("Search")
        }
    }

    private func runSearch() {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isSearching = true
        errorMessage = nil
        Task {
            do {
                results = try await YouTubeDataAPI.shared.search(query: query)
            } catch YouTubeDataAPI.APIError.missingAPIKey {
                errorMessage = "Add your YouTube Data API key in Info.plist (YOUTUBE_API_KEY) to enable search."
            } catch {
                errorMessage = "Search failed: \(error.localizedDescription)"
            }
            isSearching = false
        }
    }
}

private struct SearchResultRow: View {
    let track: Track
    let onPlay: () -> Void
    let onAddToPlaylist: (UUID) -> Void
    let onDownload: () -> Void
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: {
                Color(.secondarySystemBackground)
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.subheadline).lineLimit(1)
                Text(track.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()

            Menu {
                Button("Play", systemImage: "play.fill", action: onPlay)
                Button(library.isLiked(track.id) ? "Unlike" : "Like",
                       systemImage: library.isLiked(track.id) ? "heart.fill" : "heart") {
                    library.toggleLiked(track)
                }
                Menu("Add to playlist") {
                    ForEach(library.playlists) { playlist in
                        Button(playlist.name) { onAddToPlaylist(playlist.id) }
                    }
                }
                Button("Download for offline", systemImage: "arrow.down.circle", action: onDownload)
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlay)
    }
}
