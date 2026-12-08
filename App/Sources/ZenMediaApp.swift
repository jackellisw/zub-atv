import SwiftUI

@main
struct ZenMediaApp: App {
    @State private var model = AppModel()
    /// Set when launched with -ZenPlayURL or -ZenPlayItem: the player alone, for checking it.
    private let debugPlayer = DebugPlayer()

    init() {
        LaunchClock.reach("main")
    }

    var body: some Scene {
        WindowGroup {
            if let debugPlayer {
                DebugPlayerView(player: debugPlayer)
            } else {
                RootView(model: model)
            }
        }
    }
}

private struct RootView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            switch model.phase {
            case .launching: EmptyView()
            case .setup(let setup): SetupView(model: setup)
            case .ready(let session): MainView(session: session)
            }
        }
        .preferredColorScheme(.dark)
        .environment(model)
        .task { model.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.becameActive() }
        }
    }
}
