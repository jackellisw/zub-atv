import SwiftUI

@main
struct ZenMediaApp: App {
    @State private var model: AppModel
    /// Set when launched with -ZenPlayURL or -ZenPlayItem: the player alone, for checking it.
    private let debugPlayer: DebugPlayer?

    init() {
        LaunchClock.reach("main")
        let debug = DebugPlayer()
        debugPlayer = debug
        let appModel = AppModel()
        if debug == nil {
            appModel.start()
        }
        _model = State(initialValue: appModel)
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

    var body: some View {
        ZStack {
            LookBackground()
            switch model.phase {
            case .launching: EmptyView()
            case .setup(let setup): SetupView(model: setup)
            case .ready(let session): MainView(session: session)
            }
        }
        .overlay(alignment: .bottomTrailing) { ImageCheckReport() }
        .preferredColorScheme(.dark)
        .look(model.presets.look)
        .environment(model)
        .environment(model.presets)
        .environment(model.topBar)
        .task { model.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.becameActive() }
        }
    }
}
