import SwiftUI

struct RootTabView: View {
    @EnvironmentObject var player: AudioEngineController
    @State private var showingNowPlaying = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView {
                HomeView()
                    .tabItem { Label("Home", systemImage: "house.fill") }
                SearchView()
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                LibraryView()
                    .tabItem { Label("Library", systemImage: "books.vertical.fill") }
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
            }

            if player.currentTrack != nil {
                VStack(spacing: 6) {
                    if player.isBuffering {
                        if let progress = player.bufferingProgress {
                            ProgressView(value: progress)
                                .progressViewStyle(.linear)
                                .padding(.horizontal, 14)
                        } else {
                            ProgressView()
                        }
                    }
                    MiniPlayerBar { showingNowPlaying = true }
                }
                .padding(.bottom, 48) // sits just above the tab bar
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: player.currentTrack)
        // A sheet (not a full-screen cover) so the Now Playing screen can be
        // dismissed with the standard swipe-down gesture, as users expect.
        .sheet(isPresented: $showingNowPlaying) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
        .alert("Playback error", isPresented: Binding(
            get: { player.playbackError != nil },
            set: { if !$0 { player.playbackError = nil } }
        )) {
            Button("OK", role: .cancel) { player.playbackError = nil }
        } message: {
            Text(player.playbackError ?? "")
        }
    }
}

private struct MiniPlayerBar: View {
    @EnvironmentObject var player: AudioEngineController
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: player.currentTrack?.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: {
                Color(.secondarySystemBackground)
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(player.currentTrack?.title ?? "").font(.caption.weight(.medium)).lineLimit(1)
                Text(player.currentTrack?.artistName ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(action: player.togglePlayPause) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
            }
            Button(action: player.skipToNext) {
                Image(systemName: "forward.fill")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}
