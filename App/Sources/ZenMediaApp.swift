import SwiftUI
import ZenCore

@main
struct ZenMediaApp: App {
    private let debugPlayer = DebugPlayer()

    var body: some Scene {
        WindowGroup {
            if let debugPlayer {
                DebugPlayerView(player: debugPlayer)
            } else {
                Text("Zen Media")
                    .font(.largeTitle)
            }
        }
    }
}
