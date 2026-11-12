import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject var webPlayer: YouTubePlayerController
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var showingQueue = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: { dismiss() }) { Image(systemName: "chevron.down") }
                Spacer()
                Text("PLAYING FROM YOUTUBE").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button(action: { showingQueue = true }) { Image(systemName: "list.bullet") }
            }
            .padding()

            Spacer(minLength: 8)

            AsyncImage(url: webPlayer.currentTrack?.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: {
                RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemBackground))
            }
            .frame(width: 280, height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(radius: 16, y: 10)

            VStack(spacing: 4) {
                Text(webPlayer.currentTrack?.title ?? "Nothing playing")
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                Text(webPlayer.currentTrack?.artistName ?? " ")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 20)
            .padding(.horizontal, 24)

            HStack(spacing: 36) {
                Button(action: webPlayer.skipToPrevious) { Image(systemName: "backward.fill").font(.title2) }
                Button(action: webPlayer.togglePlayPause) {
                    Image(systemName: webPlayer.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 60))
                }
                Button(action: webPlayer.skipToNext) { Image(systemName: "forward.fill").font(.title2) }
            }
            .padding(.top, 24)

            HStack(spacing: 28) {
                Button {
                    if let track = webPlayer.currentTrack { library.toggleLiked(track) }
                } label: {
                    Image(systemName: (webPlayer.currentTrack.map { library.isLiked($0.id) } ?? false) ? "heart.fill" : "heart")
                        .foregroundStyle(.pink)
                }
                Spacer()
            }
            .font(.body)
            .padding(.horizontal, 32)
            .padding(.top, 22)

            Text("Playback uses YouTube's official embedded player, shown above the mini player. It keeps playing while the app is open; lock-screen/background playback and pitch shifting aren't available with the official API.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .padding(.top, 18)

            Spacer()
        }
        .sheet(isPresented: $showingQueue) { QueueView() }
    }
}
