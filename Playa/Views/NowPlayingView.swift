import SwiftUI
import Combine

struct NowPlayingView: View {
    @EnvironmentObject var player: AudioEngineController
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var showingQueue = false
    @State private var showingPitchControls = false
    @State private var isScrubbing = false
    @State private var scrubTime: TimeInterval = 0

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

            AsyncImage(url: player.currentTrack?.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: {
                RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemBackground))
            }
            .frame(width: 280, height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(radius: 16, y: 10)

            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Text(player.currentTrack?.title ?? "Nothing playing")
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    if let id = player.currentTrack?.id, DownloadCache.shared.isDownloaded(trackID: id) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                        Text("Offline")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }
                Text(player.currentTrack?.artistName ?? " ")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 20)
            .padding(.horizontal, 24)

            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubTime : player.currentTime },
                        set: { scrubTime = $0 }
                    ),
                    in: 0...max(player.duration, 1),
                    onEditingChanged: { editing in
                        isScrubbing = editing
                        if !editing { player.seek(to: scrubTime) }
                    }
                )
                HStack {
                    Text(format(player.currentTime)).font(.caption2.monospacedDigit())
                    Spacer()
                    Text(format(player.duration)).font(.caption2.monospacedDigit())
                }
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)

            if player.isBuffering {
                VStack(spacing: 6) {
                    if let progress = player.bufferingProgress {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                        Text("Loading \(Int(progress * 100))%")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                        Text("Loading…").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)
            }

            HStack(spacing: 36) {
                Button(action: player.skipToPrevious) { Image(systemName: "backward.fill").font(.title2) }
                Button(action: player.togglePlayPause) {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 60))
                }
                Button(action: player.skipToNext) { Image(systemName: "forward.fill").font(.title2) }
            }
            .padding(.top, 24)

            HStack(spacing: 28) {
                Button {
                    if let track = player.currentTrack { library.toggleLiked(track) }
                } label: {
                    Image(systemName: (player.currentTrack.map { library.isLiked($0.id) } ?? false) ? "heart.fill" : "heart")
                        .foregroundStyle(.pink)
                }
                Button { showingPitchControls = true } label: {
                    Label("Pitch", systemImage: "tuningfork")
                }
                Spacer()
            }
            .font(.body)
            .padding(.horizontal, 32)
            .padding(.top, 22)

            Spacer()
        }
        .sheet(isPresented: $showingQueue) { QueueView() }
        .sheet(isPresented: $showingPitchControls) { PitchControlSheet() }
    }

    private func format(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return "0:00" }
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// Sheet for the "lower the pitch" feature: pitch (in semitones, mapped to the
/// underlying AVAudioUnitTimePitch cents range) and playback speed, independent
/// of each other since AVAudioUnitTimePitch decouples the two.
private struct PitchControlSheet: View {
    @EnvironmentObject var player: AudioEngineController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Pitch") {
                    if player.pitchAvailableForCurrentTrack {
                        Slider(
                            value: Binding(
                                get: { Double(player.pitchCents) },
                                set: { player.pitchCents = Float($0) }
                            ),
                            in: -1200...1200, step: 100
                        )
                        Text(pitchLabel).font(.footnote).foregroundStyle(.secondary)
                        Button("Reset pitch") { player.pitchCents = 0 }
                    } else {
                        Text("Pitch needs a fully downloaded song. This one is streaming for a fast start — once it finishes caching in the background, play it from Library › Cached songs to use pitch.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Speed") {
                    Slider(
                        value: Binding(
                            get: { Double(player.playbackRate) },
                            set: { player.playbackRate = Float($0) }
                        ),
                        in: 0.5...1.5, step: 0.05
                    )
                    Text(String(format: "%.2fx", player.playbackRate)).font(.footnote).foregroundStyle(.secondary)
                    Button("Reset speed") { player.playbackRate = 1.0 }
                }
            }
            .navigationTitle("Pitch & speed")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }

    private var pitchLabel: String {
        let semitones = player.pitchCents / 100
        if semitones == 0 { return "Original pitch" }
        return String(format: "%.0f semitone%@ %@", abs(semitones), abs(semitones) == 1 ? "" : "s", semitones < 0 ? "lower" : "higher")
    }
}
