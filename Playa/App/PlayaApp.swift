import SwiftUI
import AVFoundation

@main
struct PlayaApp: App {
    @StateObject private var player = AudioEngineController.shared
    @StateObject private var library = LibraryStore.shared

    init() {
        // Must happen before the first play() call so the app is registered as
        // an active audio playback session — this is what keeps audio (and the
        // lock-screen transport controls) alive after the screen locks.
        NowPlayingManager.shared.configureAudioSession()
        // Wire the command routing now (before the first StateObject) so the
        // very first lock-screen tap is never missed. AudioEngineController's
        // init also assigns this, but doing it early closes the race where
        // NowPlayingManager was created before the player.
        NowPlayingManager.shared.refreshCommandEnablement()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(player)
                .environmentObject(library)
                .preferredColorScheme(.dark)
        }
    }
}
