import Foundation
import WebKit

/// Playback via YouTube's official IFrame Player API inside a WKWebView.
///
/// This replaces stream extraction (YouTubeKit) as the playback path: the
/// embedded player is the only YouTube API surface licensed for playback.
/// Trade-offs of the official API: the player must remain visible, it pauses
/// when the app is backgrounded/locked (no lock-screen playback), and raw
/// audio is never exposed (no AVAudioEngine pitch shifting).
@MainActor
final class YouTubePlayerController: NSObject, ObservableObject {
    static let shared = YouTubePlayerController()

    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var queue: [Track] = []
    @Published private(set) var queueIndex: Int = -1

    /// Single persistent web view, hosted by YouTubeWebPlayerView in
    /// RootTabView so playback continues while browsing tabs in-app.
    private(set) lazy var webView: WKWebView = makeWebView()

    private var playerReady = false
    private var hasLoadedPage = false

    private override init() {
        super.init()
    }

    // MARK: - Queue & transport

    func playQueue(_ tracks: [Track], startAt index: Int = 0) {
        guard tracks.indices.contains(index) else { return }
        queue = tracks
        queueIndex = index
        load(tracks[index])
    }

    func playTrackAtQueueIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        queueIndex = index
        load(queue[index])
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    func play() {
        evaluate("playVideo()")
        isPlaying = true
    }

    func pause() {
        evaluate("pauseVideo()")
        isPlaying = false
    }

    func skipToNext() {
        guard queueIndex + 1 < queue.count else { return }
        playTrackAtQueueIndex(queueIndex + 1)
    }

    func skipToPrevious() {
        guard queueIndex - 1 >= 0 else { return }
        playTrackAtQueueIndex(queueIndex - 1)
    }

    // MARK: - Loading

    private func load(_ track: Track) {
        currentTrack = track
        isPlaying = true
        if playerReady {
            evaluate("loadVideo('\(sanitized(track.id))')")
        } else if hasLoadedPage {
            // Page still loading; the JS keeps the requested ID in `pending`.
            evaluate("setPending('\(sanitized(track.id))')")
        } else {
            hasLoadedPage = true
            // Embed origin must identify THIS app, not youtube.com: loading the
            // page with a youtube.com base URL makes YouTube reject every embed
            // with error 152 ("video unavailable"). Use the bundle ID as origin.
            webView.loadHTMLString(Self.playerHTML(videoID: sanitized(track.id), origin: Self.appOrigin),
                                   baseURL: URL(string: Self.appOrigin))
        }
    }

    private func sanitized(_ videoID: String) -> String {
        videoID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    private func evaluate(_ js: String) {
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(self, name: "playerState")

        let view = WKWebView(frame: .zero, configuration: config)
        view.scrollView.isScrollEnabled = false
        view.backgroundColor = .black
        view.isOpaque = true
        return view
    }

    fileprivate func handleStateMessage(_ value: String) {
        switch value {
        case "ready":
            playerReady = true
        case "playing":
            isPlaying = true
        case "paused":
            isPlaying = false
        case "ended":
            isPlaying = false
            if queueIndex + 1 < queue.count {
                skipToNext()
            }
        default:
            break
        }
    }

    /// Origin the embedded player claims, e.g. https://com.yourname.playa —
    /// a third-party embed identity, as YouTube requires (errors 152/153 are
    /// returned when the origin is missing or claims to be youtube.com).
    private static var appOrigin: String {
        "https://" + (Bundle.main.bundleIdentifier ?? "com.playa.app")
    }

    private static func playerHTML(videoID: String, origin: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            html, body { margin: 0; padding: 0; background: #000; height: 100%; }
            #player { width: 100%; height: 100%; }
          </style>
        </head>
        <body>
          <div id="player"></div>
          <script src="https://www.youtube.com/iframe_api"></script>
          <script>
            var player = null;
            var pending = '\(videoID)';
            function post(state) {
              window.webkit.messageHandlers.playerState.postMessage(state);
            }
            function onYouTubeIframeAPIReady() {
              player = new YT.Player('player', {
                videoId: pending,
                playerVars: { playsinline: 1, autoplay: 1, rel: 0, origin: '\(origin)', widget_referrer: '\(origin)' },
                events: {
                  onReady: function(e) { post('ready'); e.target.playVideo(); },
                  onStateChange: function(e) {
                    if (e.data == YT.PlayerState.PLAYING) post('playing');
                    else if (e.data == YT.PlayerState.PAUSED) post('paused');
                    else if (e.data == YT.PlayerState.ENDED) post('ended');
                  }
                }
              });
            }
            function setPending(id) { pending = id; }
            function loadVideo(id) {
              if (player && player.loadVideoById) player.loadVideoById(id);
              else pending = id;
            }
            function playVideo() { if (player) player.playVideo(); }
            function pauseVideo() { if (player) player.pauseVideo(); }
          </script>
        </body>
        </html>
        """
    }
}

extension YouTubePlayerController: WKScriptMessageHandler {
    nonisolated func userContentController(_ userContentController: WKUserContentController,
                                           didReceive message: WKScriptMessage) {
        guard let value = message.body as? String else { return }
        Task { @MainActor [weak self] in
            self?.handleStateMessage(value)
        }
    }
}
