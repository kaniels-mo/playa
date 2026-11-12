import SwiftUI
import AVFoundation

@main
struct PlayaApp: App {
    @StateObject private var player = AudioEngineController.shared
    @StateObject private var webPlayer = YouTubePlayerController.shared
    @StateObject private var library = LibraryStore.shared

    init() {
        // Must happen before the first play() call so the app is registered as
        // an active audio playback session — this is what keeps audio (and the
        // lock-screen transport controls) alive after the screen locks.
        NowPlayingManager.shared.configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(player)
                .environmentObject(webPlayer)
                .environmentObject(library)
                .preferredColorScheme(.dark)
        }
    }
}
