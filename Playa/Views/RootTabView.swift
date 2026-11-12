import SwiftUI

struct RootTabView: View {
    @EnvironmentObject var webPlayer: YouTubePlayerController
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

            if webPlayer.currentTrack != nil {
                VStack(spacing: 8) {
                    // The official IFrame player must remain visible while
                    // playing, so the web view lives here above the mini bar.
                    YouTubeWebPlayerView()
                        .frame(height: 190)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 10)

                    MiniPlayerBar { showingNowPlaying = true }
                }
                .padding(.bottom, 48) // sits just above the tab bar
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: webPlayer.currentTrack)
        .fullScreenCover(isPresented: $showingNowPlaying) {
            NowPlayingView()
        }
    }
}

private struct MiniPlayerBar: View {
    @EnvironmentObject var webPlayer: YouTubePlayerController
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: webPlayer.currentTrack?.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: {
                Color(.secondarySystemBackground)
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(webPlayer.currentTrack?.title ?? "").font(.caption.weight(.medium)).lineLimit(1)
                Text(webPlayer.currentTrack?.artistName ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(action: webPlayer.togglePlayPause) {
                Image(systemName: webPlayer.isPlaying ? "pause.fill" : "play.fill")
            }
            Button(action: webPlayer.skipToNext) {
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
