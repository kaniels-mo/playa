import Foundation
import AVFoundation
import Combine

/// Core playback engine. Built on AVAudioEngine (rather than AVPlayer) specifically
/// so pitch can be shifted in real time via AVAudioUnitTimePitch — AVPlayer alone
/// doesn't expose that. Two parallel player-node chains (A/B) let one track fade
/// out while the next fades in, for gapless/crossfade playback.
@MainActor
final class AudioEngineController: ObservableObject {
    static let shared = AudioEngineController()

    // MARK: Published playback state
    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var isBuffering: Bool = false
    /// Download completion 0...1 while buffering a new track (nil = unknown /
    /// not downloading). Drives the buffering progress bar.
    @Published private(set) var bufferingProgress: Double?
    /// Last playback failure, surfaced in the UI. Previously load failures were
    /// only print()-ed, which made "tap, nothing plays" impossible to diagnose.
    @Published var playbackError: String?
    @Published var pitchCents: Float = 0 {           // -2400...2400, 0 = unchanged
        didSet { activeChain.timePitch.pitch = pitchCents }
    }
    @Published var playbackRate: Float = 1.0 {        // 0.25...4.0, 1 = normal speed
        didSet { activeChain.timePitch.rate = playbackRate }
    }
    @Published var crossfadeDuration: TimeInterval = 3.0
    @Published var isGaplessEnabled: Bool = true

    // MARK: Engine graph
    private let engine = AVAudioEngine()
    private struct Chain {
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        let eq = AVAudioUnitEQ(numberOfBands: 3)
    }
    private let chainA = Chain()
    private let chainB = Chain()
    private var usingChainA = true
    private var activeChain: Chain { usingChainA ? chainA : chainB }
    private var standbyChain: Chain { usingChainA ? chainB : chainA }

    private var displayLink: Timer?
    private var currentFile: AVAudioFile?
    private var sampleRate: Double = 44100
    private var queue: [Track] = []
    private var queueIndex: Int = -1

    /// Incremented on every load/skip/crossfade. AVAudioPlayerNode's scheduleFile
    /// completion handler fires on manual stop() as well as natural end-of-track,
    /// so every stale callback (and stale gapless-lookahead timer) checks this
    /// token and bails if playback has since moved on. Without it, skipping a
    /// track double-advances the queue.
    private var playbackGeneration = 0

    /// After seek(to:), AVAudioPlayerNode's playerTime restarts from zero, so
    /// absolute position = seekOffset + playerTime. Reset to 0 on every new track.
    private var seekOffset: TimeInterval = 0

    private init() {
        buildGraph()
        NowPlayingManager.shared.onRemoteCommand = { [weak self] command in
            self?.handle(command)
        }
        observeAudioSessionInterruptions()
    }

    /// Phone calls, Siri, alarms etc. interrupt the audio session and stop the
    /// engine. Without this, playback dies permanently until app relaunch.
    private func observeAudioSessionInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let info = notification.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
            switch type {
            case .began:
                Task { @MainActor in self.pause() }
            case .ended:
                let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                Task { @MainActor in
                    try? AVAudioSession.sharedInstance().setActive(true)
                    if !self.engine.isRunning { try? self.engine.start() }
                    if options.contains(.shouldResume) { self.play() }
                }
            @unknown default:
                break
            }
        }
    }

    private func buildGraph() {
        for chain in [chainA, chainB] {
            engine.attach(chain.player)
            engine.attach(chain.timePitch)
            engine.attach(chain.eq)
            engine.connect(chain.player, to: chain.timePitch, format: nil)
            engine.connect(chain.timePitch, to: chain.eq, format: nil)
            engine.connect(chain.eq, to: engine.mainMixerNode, format: nil)
            configureDefaultEQ(chain.eq)
        }
        try? engine.start()
    }

    private func configureDefaultEQ(_ eq: AVAudioUnitEQ) {
        let bands: [(freq: Float, type: AVAudioUnitEQFilterType)] = [
            (100, .lowShelf), (1000, .parametric), (8000, .highShelf)
        ]
        for (i, band) in bands.enumerated() {
            eq.bands[i].filterType = band.type
            eq.bands[i].frequency = band.freq
            eq.bands[i].gain = 0
            eq.bands[i].bypass = false
        }
    }

    /// Exposes the three EQ bands (bass / mid / treble) so SettingsView can bind sliders.
    var equalizerBands: [AVAudioUnitEQFilterParameters] { activeChain.eq.bands }

    // MARK: - Queue & transport

    func setQueue(_ tracks: [Track], startAt index: Int = 0) {
        queue = tracks
        queueIndex = index
        Task { await loadAndPlay(track: tracks[index], chain: activeChain, startPlayback: true) }
    }

    func play() {
        guard let file = currentFile else { return }
        activeChain.player.play()
        isPlaying = true
        startDisplayLink()
        NowPlayingManager.shared.update(track: currentTrack, isPlaying: true, currentTime: currentTime, duration: duration)
        _ = file // silence unused warning if optimized away
    }

    func pause() {
        activeChain.player.pause()
        isPlaying = false
        stopDisplayLink()
        NowPlayingManager.shared.update(track: currentTrack, isPlaying: false, currentTime: currentTime, duration: duration)
    }

    func togglePlayPause() { isPlaying ? pause() : play() }

    func skipToNext() {
        guard queueIndex + 1 < queue.count else { return }
        queueIndex += 1
        Task { await loadAndPlay(track: queue[queueIndex], chain: standbyChainAndSwap(), startPlayback: true) }
    }

    func skipToPrevious() {
        guard queueIndex - 1 >= 0 else { return }
        queueIndex -= 1
        Task { await loadAndPlay(track: queue[queueIndex], chain: standbyChainAndSwap(), startPlayback: true) }
    }

    func seek(to time: TimeInterval) {
        guard let file = currentFile else { return }
        // Bump generation BEFORE stop(): stop() synchronously fires the previous
        // scheduleFile completion handler, which would otherwise be mistaken for
        // a natural end-of-track and skip to the next song.
        playbackGeneration += 1
        let generation = playbackGeneration
        activeChain.player.stop()
        let framePosition = AVAudioFramePosition(time * sampleRate)
        let remainingFrames = AVAudioFrameCount(max(file.length - framePosition, 0))
        guard remainingFrames > 0 else { return }
        activeChain.player.scheduleSegment(file, startingFrame: framePosition, frameCount: remainingFrames, at: nil) { [weak self] in
            Task { @MainActor in self?.handleTrackFinished(generation: generation) }
        }
        currentTime = time
        seekOffset = time
        if isPlaying { activeChain.player.play() }
    }

    private func standbyChainAndSwap() -> Chain {
        let next = standbyChain
        usingChainA.toggle()
        return next
    }

    // MARK: - Loading

    private func loadAndPlay(track: Track, chain: Chain, startPlayback: Bool) async {
        playbackGeneration += 1
        let generation = playbackGeneration
        seekOffset = 0
        // Stop the previous song IMMEDIATELY. Before this, the old chain kept
        // playing underneath while the new track downloaded — the user heard
        // the old song "in the background" behind the loading UI. Generation
        // is already bumped, so the stop() completion callbacks are ignored.
        chainA.player.stop()
        chainB.player.stop()
        isPlaying = false
        stopDisplayLink()
        currentTime = 0
        duration = 0
        isBuffering = true
        bufferingProgress = nil
        playbackError = nil
        currentTrack = track
        NowPlayingManager.shared.update(track: track, isPlaying: false, currentTime: 0, duration: 0)
        var stage = "resolving/downloading the audio stream"
        do {
            let localURL = try await DownloadCache.shared.localFileURL(for: track) { [weak self] progress in
                Task { @MainActor in
                    guard let self, generation == self.playbackGeneration else { return }
                    self.bufferingProgress = progress
                }
            }
            // A newer tap superseded this load while it was downloading.
            // Bail instead of starting a stale song over the current one.
            guard generation == playbackGeneration else { return }
            stage = "opening the downloaded audio file"
            let file: AVAudioFile
            do {
                file = try AVAudioFile(forReading: localURL)
            } catch {
                // A previously cached file may be a saved HTTP error page from
                // before download validation existed. Evict so the next tap
                // re-downloads instead of failing on the same bad file forever.
                await DownloadCache.shared.evictCachedStream(for: track)
                throw error
            }
            currentFile = file
            sampleRate = file.processingFormat.sampleRate
            duration = Double(file.length) / sampleRate

            chain.player.stop()
            chain.player.scheduleFile(file, at: nil) { [weak self] in
                Task { @MainActor in self?.handleTrackFinished(generation: generation) }
            }
            chain.timePitch.pitch = pitchCents
            chain.timePitch.rate = playbackRate

            if !engine.isRunning { try? engine.start() }
            if startPlayback {
                chain.player.play()
                isPlaying = true
                startDisplayLink()
            }
            isBuffering = false
            bufferingProgress = nil
            NowPlayingManager.shared.update(track: track, isPlaying: isPlaying, currentTime: 0, duration: duration)
            scheduleGaplessLookahead(generation: generation)
        } catch {
            guard generation == playbackGeneration else { return }
            isBuffering = false
            bufferingProgress = nil
            playbackError = "Couldn't play \u{201C}\(track.title)\u{201D} — failed while \(stage): \(error.localizedDescription) Tap the song again to retry."
            print("Playa: failed to load \(track.id) at stage '\(stage)': \(error)")
        }
    }

    private func handleTrackFinished(generation: Int) {
        // Stale callback from a stopped/replaced player node — ignore.
        guard generation == playbackGeneration else { return }
        if queueIndex + 1 < queue.count {
            skipToNext()
        } else {
            isPlaying = false
            stopDisplayLink()
        }
    }

    /// Fires ~`crossfadeDuration` seconds before the current track ends: pre-loads
    /// the next track into the standby chain and cross-fades main-mixer volume
    /// between the two chains so there's no silence gap between songs.
    private func scheduleGaplessLookahead(generation: Int) {
        guard isGaplessEnabled, queueIndex + 1 < queue.count, duration > crossfadeDuration else { return }
        let delay = max(duration - crossfadeDuration, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.isPlaying, generation == self.playbackGeneration else { return }
            Task { await self.crossfadeToNext() }
        }
    }

    private func crossfadeToNext() async {
        let outgoing = activeChain
        let nextTrack = queue[queueIndex + 1]
        queueIndex += 1
        let incoming = standbyChainAndSwap()

        playbackGeneration += 1
        let generation = playbackGeneration

        do {
            let localURL = try await DownloadCache.shared.localFileURL(for: nextTrack)
            // User tapped a different song while this crossfade downloaded.
            guard generation == playbackGeneration else { return }
            let file = try AVAudioFile(forReading: localURL)
            incoming.player.scheduleFile(file, at: nil) { [weak self] in
                Task { @MainActor in self?.handleTrackFinished(generation: generation) }
            }
            incoming.timePitch.pitch = pitchCents
            incoming.timePitch.rate = playbackRate
            incoming.player.volume = 0
            incoming.player.play()

            currentTrack = nextTrack
            currentFile = file
            duration = Double(file.length) / file.processingFormat.sampleRate
            currentTime = 0
            seekOffset = 0
            scheduleGaplessLookahead(generation: generation)

            let steps = 20
            for i in 0...steps {
                let t = Float(i) / Float(steps)
                outgoing.player.volume = 1 - t
                incoming.player.volume = t
                try? await Task.sleep(nanoseconds: UInt64(crossfadeDuration / Double(steps) * 1_000_000_000))
            }
            outgoing.player.stop()
            outgoing.player.volume = 1
        } catch {
            print("Playa: crossfade failed, falling back to hard cut: \(error)")
        }
    }

    // MARK: - Progress ticking

    private func startDisplayLink() {
        stopDisplayLink()
        displayLink = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func tick() {
        guard let nodeTime = activeChain.player.lastRenderTime,
              let playerTime = activeChain.player.playerTime(forNodeTime: nodeTime) else { return }
        currentTime = seekOffset + Double(playerTime.sampleTime) / playerTime.sampleRate
        NowPlayingManager.shared.update(track: currentTrack, isPlaying: isPlaying, currentTime: currentTime, duration: duration)
    }

    private func handle(_ command: NowPlayingManager.RemoteCommand) {
        switch command {
        case .play: play()
        case .pause: pause()
        case .toggle: togglePlayPause()
        case .next: skipToNext()
        case .previous: skipToPrevious()
        case .seek(let time): seek(to: time)
        }
    }
}
