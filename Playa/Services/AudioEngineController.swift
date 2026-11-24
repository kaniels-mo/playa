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
        didSet {
            activeChain.timePitch.rate = playbackRate
            if playbackMode == .streaming && isPlaying { streamPlayer.rate = playbackRate }
        }
    }
    /// How the current track is playing. Streaming starts almost instantly;
    /// the engine path (local file) is what makes pitch shifting possible.
    enum PlaybackMode: Equatable { case streaming, engine }
    @Published private(set) var playbackMode: PlaybackMode = .engine
    /// True when the current track's file is fully in the local cache, so the
    /// pitch controls can work on it (Library > Cached songs plays this way).
    var pitchAvailableForCurrentTrack: Bool { playbackMode == .engine }
    @Published var crossfadeDuration: TimeInterval = 1.0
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

    // Streaming path (fast start). AVPlayer plays the resolved URL with
    // range requests; pitch is unavailable there by design.
    private let streamPlayer = AVPlayer()
    private var streamEndObserver: NSObjectProtocol?
    private var itemStatusObserver: NSKeyValueObservation?
    private var queuePrefersEngine = false

    private var displayLink: Timer?
    private var currentFile: AVAudioFile?
    private var sampleRate: Double = 44100
    private var queue: [Track] = []
    private var queueIndex: Int = -1
    // Prevents scheduleGaplessLookahead from scheduling multiple overlapping
    // timers; set true while a crossfade is in progress, cleared when done/aborted.
    private var isCrossfading = false
    private var crossfadeTask: Task<Void, Never>?
    // Absolute dispatch timestamp for the next gapless fire, nil = not scheduled.
    private var gaplessWorkItem: DispatchWorkItem?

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
        // Start as soon as a little audio is buffered instead of waiting for
        // AVPlayer's conservative stall-avoidance buffer.
        streamPlayer.automaticallyWaitsToMinimizeStalling = false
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
                // AirPods stem-press often arrives as .began; but the
                // remote-command path already toggled isPlaying. Avoid double
                // pause flipping the flag twice — only pause if currently playing.
                Task { @MainActor in self.pause() }
            case .ended:
                let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                Task { @MainActor in
                    try? AVAudioSession.sharedInstance().setActive(true)
                    if !self.engine.isRunning { try? self.engine.start() }
                    // Do NOT auto-resume on every .ended — AirPods pause via
                    // AVRCP sends .began/.ended without shouldResume, and
                    // auto-play would fight the user's pause. Only honour
                    // shouldResume (phone call / Siri).
                    if options.contains(.shouldResume) { self.play() }
                }
            @unknown default:
                break
            }
        }
        // AirPods disconnect pauses; reconnect should not auto-resume either.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // Refresh remote enablement so AVRCP routes correctly to AirPods
            // after a Bluetooth hop; AVAudioEngine needs a restart if it
            // was suspended by the hop.
            Task { @MainActor [self] in
                NowPlayingManager.shared.refreshCommandEnablement()
                if !self.engine.isRunning {
                    try? self.engine.start()
                }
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

    /// - parameter forceEngine: play through the local-file engine even when
    ///   streaming would be faster (Library > Cached songs, for pitch control).
    ///   When gapless/crossfade is on, we always route through the two-chain
    ///   engine so manual taps also crossfade smoothly.
    func setQueue(_ tracks: [Track], startAt index: Int = 0, forceEngine: Bool = false) {
        queue = tracks
        queueIndex = index
        // Force engine whenever crossfade is enabled so the manual-tap path
        // gets the same two-chain equal-power fade as gapless skip.
        let wantEngine = forceEngine || (isGaplessEnabled && crossfadeDuration > 0)
        queuePrefersEngine = wantEngine
        // For a crossfade-capable tap we need two distinct chains: capture the
        // outgoing chain inside loadAndPlay and hand it the standby chain.
        if isPlaying && isGaplessEnabled && crossfadeDuration > 0 {
            let incoming = standbyChainAndSwap()
            Task { await loadAndPlay(track: tracks[index], chain: incoming, startPlayback: true) }
        } else {
            Task { await loadAndPlay(track: tracks[index], chain: activeChain, startPlayback: true) }
        }
    }

    func play() {
        NowPlayingManager.shared.ensureSessionForPlayback()
        if playbackMode == .streaming {
            streamPlayer.play()
            if playbackRate != 1.0 { streamPlayer.rate = playbackRate }
            isPlaying = true
            startDisplayLink()
            NowPlayingManager.shared.update(track: currentTrack, isPlaying: true, currentTime: currentTime, duration: duration)
            NowPlayingManager.shared.refreshCommandEnablement()
            return
        }
        guard currentFile != nil else { return }
        activeChain.player.play()
        isPlaying = true
        startDisplayLink()
        NowPlayingManager.shared.update(track: currentTrack, isPlaying: true, currentTime: currentTime, duration: duration)
        NowPlayingManager.shared.refreshCommandEnablement()
    }

    func pause() {
        if playbackMode == .streaming {
            streamPlayer.pause()
        } else {
            activeChain.player.pause()
        }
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
        if playbackMode == .streaming {
            streamPlayer.seek(to: CMTime(seconds: time, preferredTimescale: 600))
            currentTime = time
            // Fast-forwarding a streamed track must still arm the crossfade
            // — otherwise a seek to near the end leaves the user with a hard cut.
            scheduleGaplessLookahead(generation: playbackGeneration)
            return
        }
        guard let file = currentFile else { return }
        // Bump generation BEFORE stop(): stop() synchronously fires the previous
        // scheduleFile completion handler, which would otherwise be mistaken for
        // a natural end-of-track and skip to the next song.
        playbackGeneration += 1
        let generation = playbackGeneration
        activeChain.player.stop()
        let framePosition = AVAudioFramePosition(time * sampleRate)
        let remainingFrames = AVAudioFrameCount(max(file.length - framePosition, 0))
        guard remainingFrames > 0 else {
            // Seeking to the very end — immediately crossfade to next.
            handleTrackFinished(generation: generation)
            return
        }
        activeChain.player.scheduleSegment(file, startingFrame: framePosition, frameCount: remainingFrames, at: nil) { [weak self] in
            Task { @MainActor in self?.handleTrackFinished(generation: generation) }
        }
        currentTime = time
        seekOffset = time
        if isPlaying { activeChain.player.play() }
        // Re-arm the lookahead for the new position so a fast-forward still
        // crossfades — the old DispatchQueue timer was keyed to the original
        // start and its generation is now stale.
        scheduleGaplessLookahead(generation: generation)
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
        cancelGaplessTimer()
        seekOffset = 0
        let wasPlaying = isPlaying
        let shouldCrossfade = wasPlaying && isGaplessEnabled && crossfadeDuration > 0
        // Capture the chain that is currently audible before any stops.
        // We do not stop immediately when we are going to crossfade — the
        // outgoing level is ramped while the new file is prepared.
        let outgoingChain: Chain? = shouldCrossfade ? activeChain : nil
        if !shouldCrossfade {
            // Hard cut path — no audible tail underneath the loading UI.
            chainA.player.stop()
            chainB.player.stop()
            streamPlayer.pause()
            if let streamEndObserver {
                NotificationCenter.default.removeObserver(streamEndObserver)
                self.streamEndObserver = nil
            }
            isPlaying = false
            stopDisplayLink()
        } else {
            // Crossfade path: stop the streaming player (has no engine volume)
            // but leave the outgoing engine chain alive so it can fade.
            streamPlayer.pause()
            if let streamEndObserver {
                NotificationCenter.default.removeObserver(streamEndObserver)
                self.streamEndObserver = nil
            }
        }
        currentTime = 0
        duration = 0
        isBuffering = true
        bufferingProgress = nil
        playbackError = nil
        currentTrack = track
        NowPlayingManager.shared.update(track: track, isPlaying: false, currentTime: 0, duration: 0)
        var stage = "resolving the audio stream"
        do {
            // Fast path decision: stream unless the file is already fully
            // cached, pitch is in use, or this queue asked for the engine
            // (Library > Cached songs). Streaming starts in ~1-3 s; the song
            // is then downloaded in the background so it becomes cached.
            let cachedURL = await DownloadCache.shared.cachedFileURL(for: track)
            guard generation == playbackGeneration else { return }
            let useEngine = queuePrefersEngine || pitchCents != 0 || cachedURL != nil
            if !useEngine {
                playbackMode = .streaming
                let streamURL = try await YouTubeStreamService.shared.resolveAudioURL(videoID: track.id)
                guard generation == playbackGeneration else { return }
                startStreaming(url: streamURL, track: track, generation: generation, startPlayback: startPlayback)
                isBuffering = false
                bufferingProgress = nil
                Task { _ = try? await DownloadCache.shared.localFileURL(for: track) }
                return
            }

            playbackMode = .engine
            stage = "downloading the audio stream"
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

            // If we arrived via a crossfade-capable manual tap, ramp the new
            // chain from 0 while the captured outgoing chain fades to 0.
            if let outgoing = outgoingChain, outgoing.player !== chain.player {
                chain.player.volume = 0
                chain.player.play()
                // Note: we have not yet set isPlaying true for display; keep the
                // outgoing song audible during the fade by not pausing it.
                let steps = max(Int(crossfadeDuration * 50), 1) // 50 Hz volume automation
                let total = crossfadeDuration
                for i in 0...steps {
                    guard generation == playbackGeneration else {
                        // Another tap superseded this fade — stop both to kill double audio.
                        outgoing.player.stop()
                        chain.player.stop()
                        outgoing.player.volume = 1
                        chain.player.volume = 1
                        return
                    }
                    let t = Float(i) / Float(steps)
                    outgoing.player.volume = 1 - t
                    chain.player.volume = t
                    try? await Task.sleep(nanoseconds: UInt64(total / Double(steps) * 1_000_000_000))
                }
                // Double-check generation after the fade; if superseded, don't leave a
                // dangling player audible underneath the new track.
                guard generation == playbackGeneration else {
                    outgoing.player.stop()
                    chain.player.stop()
                    outgoing.player.volume = 1
                    chain.player.volume = 1
                    return
                }
                outgoing.player.stop()
                outgoing.player.volume = 1
                chain.player.volume = 1
            } else if let _ = outgoingChain {
                // Incoming reuses same chain as outgoing (rare after swap fix) — hard cut
                if startPlayback {
                    // Need to stop the far chain that was maybe leftover from prior crossfade
                    let other = (chain.player === chainA.player) ? chainB : chainA
                    other.player.stop()
                    other.player.volume = 1
                    chain.player.play()
                }
            } else {
                // Hard cut — ensure the idle chain is silent.
                let other = (chain.player === chainA.player) ? chainB : chainA
                other.player.stop()
                other.player.volume = 1
                if startPlayback {
                    chain.player.play()
                }
            }
            isPlaying = startPlayback
            if startPlayback { startDisplayLink() }
            isBuffering = false
            bufferingProgress = nil
            NowPlayingManager.shared.update(track: track, isPlaying: isPlaying, currentTime: 0, duration: duration)
            scheduleGaplessLookahead(generation: generation)
            prefetchNextInQueue()
        } catch {
            guard generation == playbackGeneration else { return }
            isBuffering = false
            bufferingProgress = nil
            playbackError = "Couldn't play \u{201C}\(track.title)\u{201D} — failed while \(stage): \(error.localizedDescription) Tap the song again to retry."
            print("Playa: failed to load \(track.id) at stage '\(stage)': \(error)")
        }
    }

    /// Warms the signed-URL cache for likely next taps (search results, the
    /// next song in the queue) so tapping them skips stream resolution —
    /// usually the slowest part of starting a stream.
    /// Uses unstructured tasks with .userInitiated priority so they run
    /// ahead of the tap handler instead of competing with it.
    /// Lightweight warm for likely next taps — resolves only the single
    /// next URL, does NOT download whole files. Downloading whole files
    /// for 3+ tracks at once was the "buffers 3 songs at once" symptom.
    func prefetch(_ tracks: [Track]) {
        guard let first = tracks.first else { return }
        Task(priority: .userInitiated) { _ = try? await YouTubeStreamService.shared.resolveAudioURL(videoID: first.id) }
    }

    private func prefetchNextInQueue() {
        guard queueIndex + 1 < queue.count else { return }
        let next = queue[queueIndex + 1]
        // Only resolve the next stream URL — the full file is downloaded
        // lazily by LocalFileURL when the crossfade lookahead actually needs it,
        // not eagerly for every queue item.
        Task(priority: .utility) { _ = try? await YouTubeStreamService.shared.resolveAudioURL(videoID: next.id) }
    }

    private func startStreaming(url: URL, track: Track, generation: Int, startPlayback: Bool) {
        let item = AVPlayerItem(url: url)
        // Aggressive low-latency buffer: start as soon as a few hundred ms
        // are fetched instead of waiting for AVPlayer's default forward
        // buffer (~10 s). Small value = fastest time-to-first-tone.
        item.preferredForwardBufferDuration = 0.5
        item.preferredPeakBitRate = 0  // let AVFoundation negotiate
        streamEndObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleTrackFinished(generation: generation) }
        }
        // Observe item status to surface buffering quickly instead of
        // waiting for the 0.5s display-link tick. Retain the observation
        // until the next item replaces it.
        itemStatusObserver?.invalidate()
        itemStatusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, self.playbackGeneration == generation else { return }
                switch item.status {
                case .readyToPlay:
                    self.isBuffering = false
                    self.bufferingProgress = nil
                    if startPlayback, !self.isPlaying {
                        self.isPlaying = true
                        self.startDisplayLink()
                    }
                case .failed:
                    self.isBuffering = false
                    self.playbackError = "Streaming failed: \(item.error?.localizedDescription ?? "unknown error")"
                @unknown default: break
                }
            }
        }
        streamPlayer.replaceCurrentItem(with: item)
        duration = track.duration
        currentTime = 0
        seekOffset = 0
        if startPlayback {
            streamPlayer.playImmediately(atRate: playbackRate)
            isPlaying = true
            startDisplayLink()
        }
        NowPlayingManager.shared.update(track: track, isPlaying: isPlaying, currentTime: 0, duration: duration)
        prefetchNextInQueue()
    }

    private func handleTrackFinished(generation: Int) {
        // Stale callback from a stopped/replaced player node — ignore.
        guard generation == playbackGeneration else { return }
        if queueIndex + 1 < queue.count {
            skipToNext()
        } else if !queue.isEmpty {
            // Loop the playlist queue — restart from the first song.
            queueIndex = 0
            Task { await loadAndPlay(track: queue[0], chain: standbyChainAndSwap(), startPlayback: true) }
        } else {
            isPlaying = false
            stopDisplayLink()
        }
    }

    private func cancelGaplessTimer() {
        gaplessWorkItem?.cancel()
        gaplessWorkItem = nil
        crossfadeTask?.cancel()
        crossfadeTask = nil
    }

    /// Fires ~`crossfadeDuration` seconds before the current track ends: pre-loads
    /// the next track into the standby chain and cross-fades main-mixer volume
    /// between the two chains so there's no silence gap between songs.
    /// Called on track load and on every seek so a fast-forward still
    /// crossfades — the old DispatchQueue timer was keyed to the original
    /// start and its generation is now stale.
    /// Uses a single cancellable work item to prevent overlapping timers
    /// from racing, which was the source of intermittent hard cuts.
    private func scheduleGaplessLookahead(generation: Int) {
        cancelGaplessTimer()
        guard isGaplessEnabled, queueIndex + 1 < queue.count, duration > crossfadeDuration, duration > 0 else { return }
        let remaining = max(duration - max(currentTime, 0), 0)
        guard remaining > crossfadeDuration else {
            // Already inside the fade window (e.g. slider dragged to the last
            // second) — crossfade immediately rather than waiting for the
            // natural end-of-track hard cut.
            guard !isCrossfading else { return }
            if isPlaying {
                crossfadeTask = Task { await self.crossfadeToNext() }
            }
            return
        }
        let delay = max(remaining - crossfadeDuration, 0)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isPlaying, generation == self.playbackGeneration else { return }
            guard !self.isCrossfading else { return }
            guard self.currentTime + self.crossfadeDuration >= self.duration - 0.1 else {
                self.scheduleGaplessLookahead(generation: self.playbackGeneration)
                return
            }
            self.crossfadeTask = Task { await self.crossfadeToNext() }
        }
        gaplessWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func crossfadeToNext() async {
        guard !isCrossfading else { return }
        isCrossfading = true
        defer { isCrossfading = false }
        let outgoing = activeChain
        let nextTrack = queue[queueIndex + 1]
        queueIndex += 1
        let incoming = standbyChainAndSwap()

        playbackGeneration += 1
        let generation = playbackGeneration

        do {
            let localURL = try await DownloadCache.shared.localFileURL(for: nextTrack)
            // User tapped a different song while this crossfade downloaded.
            guard generation == playbackGeneration else {
                // Superseded — ensure no dangling second voice.
                outgoing.player.stop()
                incoming.player.stop()
                outgoing.player.volume = 1
                incoming.player.volume = 1
                return
            }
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
                guard generation == playbackGeneration else {
                    outgoing.player.stop()
                    incoming.player.stop()
                    outgoing.player.volume = 1
                    incoming.player.volume = 1
                    return
                }
                let t = Float(i) / Float(steps)
                outgoing.player.volume = 1 - t
                incoming.player.volume = t
                try? await Task.sleep(nanoseconds: UInt64(crossfadeDuration / Double(steps) * 1_000_000_000))
            }
            guard generation == playbackGeneration else {
                outgoing.player.stop()
                incoming.player.stop()
                outgoing.player.volume = 1
                incoming.player.volume = 1
                return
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
        if playbackMode == .streaming {
            let t = streamPlayer.currentTime().seconds
            if t.isFinite { currentTime = t }
            if let itemDuration = streamPlayer.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0 {
                duration = itemDuration
            }
            NowPlayingManager.shared.update(track: currentTrack, isPlaying: isPlaying, currentTime: currentTime, duration: duration)
            return
        }
        guard let nodeTime = activeChain.player.lastRenderTime,
              let playerTime = activeChain.player.playerTime(forNodeTime: nodeTime) else { return }
        currentTime = seekOffset + Double(playerTime.sampleTime) / playerTime.sampleRate

        // Poll-based crossfade trigger — reliable even when a DispatchQueue timer
        // would have been stale after pause/resume or a metadata-poor duration.
        // Fires when remaining time is within the fade window and we are not
        // already crossfading.
        if isGaplessEnabled, queueIndex + 1 < queue.count, duration > 0, !isCrossfading, isPlaying {
            let remaining = duration - currentTime
            if remaining <= crossfadeDuration + 0.05, remaining > 0 || currentTime > 0 {
                crossfadeTask = Task { await self.crossfadeToNext() }
            }
        }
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
