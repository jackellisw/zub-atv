import ZenCore

/// What an engine has reported about the current file. `state` is the one value the app sees.
struct EnginePlayback: Hashable {
    enum Phase: Hashable {
        case idle
        /// The file is asked for; the engine has not opened it yet.
        case opening
        /// The engine opened the file and knows its tracks; no frame yet.
        case opened
        case loaded
        case failed(PlayerError)
    }

    var phase = Phase.idle
    var paused = false
    /// Waiting for data: the cache ran dry.
    var stalled = false
    var seeking = false
    var ended = false

    var state: PlayerState {
        switch phase {
        case .idle: .idle
        case .opening, .opened: .loading
        case .failed(let error): .failed(error)
        case .loaded:
            if ended { .ended }
            else if paused { .paused }
            else if stalled || seeking { .buffering }
            else { .playing }
        }
    }

    /// Track choices sent before this would be overwritten when the engine opens the file.
    var fileIsOpen: Bool { phase == .opened || phase == .loaded }
}
