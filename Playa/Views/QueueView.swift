import SwiftUI

struct QueueView: View {
    @EnvironmentObject var webPlayer: YouTubePlayerController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let current = webPlayer.currentTrack {
                    Section("Now playing") {
                        TrackRow(track: current)
                    }
                }
                if !webPlayer.queue.isEmpty {
                    Section("Queue") {
                        ForEach(Array(webPlayer.queue.enumerated()), id: \.element.id) { index, track in
                            Button {
                                webPlayer.playTrackAtQueueIndex(index)
                                dismiss()
                            } label: {
                                TrackRow(track: track)
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .navigationTitle("Queue")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct TrackRow: View {
    let track: Track
    var body: some View {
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
    }
}
