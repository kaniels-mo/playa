import SwiftUI
import Combine

struct SearchView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: AudioEngineController

    @State private var query = ""
    @State private var results: [Track] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var suggestions: [String] = []
    @State private var submittedQuery = ""

    private var showingSuggestions: Bool {
        !suggestions.isEmpty
            && !query.trimmingCharacters(in: .whitespaces).isEmpty
            && query != submittedQuery
    }

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.secondary).font(.footnote)
                }
                if showingSuggestions {
                    Section {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                query = suggestion
                                runSearch()
                            } label: {
                                Label(suggestion, systemImage: "magnifyingglass")
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                ForEach(results) { track in
                    SearchResultRow(track: track) {
                        library.remember(track)
                        player.setQueue(results, startAt: results.firstIndex(of: track) ?? 0)
                        library.recordPlay(of: track)
                    } onAddToPlaylist: { playlistID in
                        library.add(track: track, to: playlistID)
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Search songs or artists")
            .onSubmit(of: .search) { runSearch() }
            .task(id: query) {
                let trimmed = query.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, trimmed != submittedQuery else {
                    suggestions = []
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
                if Task.isCancelled { return }
                let fetched = await YouTubeDataAPI.shared.searchSuggestions(for: trimmed)
                guard query.trimmingCharacters(in: .whitespaces) == trimmed else { return }
                suggestions = fetched.filter { $0.lowercased() != trimmed.lowercased() }
            }
            .overlay {
                if isSearching { ProgressView() }
                else if results.isEmpty && !query.isEmpty { ContentUnavailableView.search }
            }
            .navigationTitle("Search")
        }
    }

    private func runSearch() {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        submittedQuery = query
        suggestions = []
        isSearching = true
        errorMessage = nil
        Task {
            do {
                results = try await YouTubeDataAPI.shared.search(query: query)
                // Do not prefetch 3 tracks here — it created concurrent
                // downloads for songs the user hadn't chosen. Single-track
                // prefetch happens in setQueue via prefetchNextInQueue.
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
    @EnvironmentObject var library: LibraryStore
    @State private var isDownloaded: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: {
                Color(.secondarySystemBackground)
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(track.title).font(.subheadline).lineLimit(1)
                    if isDownloaded {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
                }
                HStack(spacing: 4) {
                    Text(track.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if isDownloaded {
                        Text("• Offline").font(.caption2.weight(.medium)).foregroundStyle(.green)
                    }
                }
            }
            Spacer()

            if isDownloaded {
                Image(systemName: "internaldrive.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }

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
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlay)
        .task {
            isDownloaded = DownloadCache.shared.isDownloaded(trackID: track.id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .downloadCacheDidUpdate)) { _ in
            isDownloaded = DownloadCache.shared.isDownloaded(trackID: track.id)
        }
    }
}
