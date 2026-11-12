import SwiftUI
import WebKit

/// Hosts the single persistent WKWebView owned by YouTubePlayerController.
/// The embedded YouTube player must stay visible while playing, so this
/// lives in RootTabView above the mini player bar.
struct YouTubeWebPlayerView: UIViewRepresentable {
    @EnvironmentObject var webPlayer: YouTubePlayerController

    func makeUIView(context: Context) -> WKWebView {
        webPlayer.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
