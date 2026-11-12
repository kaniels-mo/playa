import SwiftUI

struct QueueView: View {
    @EnvironmentObject var player: AudioEngineController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let current = player.currentTrack {
                    Section("Now playing") {
                        TrackRow(track: current)
                    }
                }
                Section("Up next") {
                    Text("Queue reordering hooks into AudioEngineController.queue — expose it as @Published if you want drag-to-reorder here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
