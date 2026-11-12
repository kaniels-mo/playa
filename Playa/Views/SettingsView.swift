import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var player: AudioEngineController
    @State private var sleepTimerMinutes: Int?
    @State private var sleepTimerTask: Task<Void, Never>?

    private let sleepOptions = [5, 15, 30, 45, 60]

    var body: some View {
        NavigationStack {
            Form {
                Section("Playback") {
                    Toggle("Gapless / crossfade", isOn: $player.isGaplessEnabled)
                    if player.isGaplessEnabled {
                        Stepper("Crossfade: \(Int(player.crossfadeDuration))s",
                                value: $player.crossfadeDuration, in: 0...12)
                    }
                }

                Section("Equalizer") {
                    ForEach(Array(player.equalizerBands.enumerated()), id: \.offset) { index, band in
                        VStack(alignment: .leading) {
                            Text(eqLabel(for: index))
                            Slider(value: Binding(
                                get: { Double(band.gain) },
                                set: { player.equalizerBands[index].gain = Float($0) }
                            ), in: -12...12)
                        }
                    }
                }

                Section("Sleep timer") {
                    Picker("Stop playback in", selection: $sleepTimerMinutes) {
                        Text("Off").tag(Int?.none)
                        ForEach(sleepOptions, id: \.self) { minutes in
                            Text("\(minutes) min").tag(Int?.some(minutes))
                        }
                    }
                    .onChange(of: sleepTimerMinutes) { _, newValue in
                        scheduleSleepTimer(minutes: newValue)
                    }
                }

                Section("Storage") {
                    Button("Free up cached streams", role: .destructive) {
                        Task { await DownloadCache.shared.clearStreamCache() }
                    }
                }

                Section("About") {
                    LabeledContent("Audio source", value: "YouTube (personal use)")
                    Text("Playa resolves audio for playback and caches it locally so pitch shifting and lock-screen controls work offline-first once a track has loaded.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }

    private func eqLabel(for index: Int) -> String {
        switch index {
        case 0: return "Bass"
        case 1: return "Mid"
        default: return "Treble"
        }
    }

    private func scheduleSleepTimer(minutes: Int?) {
        sleepTimerTask?.cancel()
        guard let minutes else { return }
        sleepTimerTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { player.pause() }
        }
    }
}
