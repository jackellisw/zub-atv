#if os(tvOS)
import AVFoundation
import AVKit
import os
import UIKit

/// Asks the TV for the mode that suits the playing video, and hands the mode back on `restore`.
/// The TV follows only when the user's Match Content settings allow it.
@MainActor
final class DisplayMatcher {
    private weak var window: UIWindow?
    /// Names the mode last asked for; nil means the system default mode.
    private var requested: AnyHashable?

    /// The mode mpv's output needs, from the video parameters mpv reports.
    func match(_ criteria: DisplayCriteria?, in window: UIWindow, stopVideo: @escaping @MainActor () -> Void, startVideo: () -> Void) async {
        let display = criteria.flatMap { c in c.formatDescription().map { AVDisplayCriteria(refreshRate: c.refreshRate, formatDescription: $0) } }
        await match(display, key: criteria.map(AnyHashable.init), in: window, stopVideo: stopVideo, startVideo: startVideo)
    }

    @MainActor
    private final class SwitchState {
        var stopped = false
        var switchStarted = false
        var settled = false
        var continuation: CheckedContinuation<Void, Never>?
        let stopVideo: @MainActor () -> Void

        init(stopVideo: @escaping @MainActor () -> Void) {
            self.stopVideo = stopVideo
        }

        func handle(inProgress: Bool) {
            if inProgress {
                switchStarted = true
                if !stopped {
                    stopped = true
                    stopVideo()
                }
            } else if switchStarted {
                finish()
            }
        }

        func finish() {
            guard !settled else { return }
            settled = true
            let pending = continuation
            continuation = nil
            pending?.resume()
        }
    }

    /// Requests `criteria` and only pauses/restarts video output when the TV actually initiates
    /// an HDMI mode switch, using KVO instead of a 100 ms polling loop.
    func match(
        _ criteria: AVDisplayCriteria?, key: AnyHashable?, in window: UIWindow,
        stopVideo: @escaping @MainActor () -> Void = {}, startVideo: () -> Void = {}
    ) async {
        let manager = window.avDisplayManager
        guard let criteria, key != requested else { return }
        guard manager.isDisplayCriteriaMatchingEnabled else {
            log.info("Match Content is off, display mode left alone")
            return
        }
        self.window = window
        requested = key
        log.notice("requesting display mode \(String(describing: key), privacy: .public)")

        let state = SwitchState(stopVideo: stopVideo)
        let observation = manager.observe(\.isDisplayModeSwitchInProgress, options: [.new]) { _, change in
            let inProgress = change.newValue ?? false
            Task { @MainActor in state.handle(inProgress: inProgress) }
        }
        defer { observation.invalidate() }

        manager.preferredDisplayCriteria = criteria
        if manager.isDisplayModeSwitchInProgress {
            state.handle(inProgress: true)
        }

        // Wait briefly (~30 ms) to see if an HDMI switch starts; if not, the TV is already in the
        // requested mode and we avoid tearing down VideoToolbox/MoltenVK or wasting 100+ ms.
        if !state.switchStarted {
            try? await Task.sleep(for: .milliseconds(30))
            if manager.isDisplayModeSwitchInProgress {
                state.handle(inProgress: true)
            }
        }

        if state.switchStarted && manager.isDisplayModeSwitchInProgress && !state.settled {
            let timeoutTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                state.finish()
            }
            await withCheckedContinuation { cont in
                if state.settled || !manager.isDisplayModeSwitchInProgress {
                    cont.resume()
                } else {
                    state.continuation = cont
                }
            }
            timeoutTask.cancel()
        }

        if state.stopped {
            startVideo()
        }
    }

    func restore() {
        guard requested != nil else { return }
        window?.avDisplayManager.preferredDisplayCriteria = nil
        requested = nil
    }
}

private let log = Logger(subsystem: "ZenPlayer", category: "display")
#endif
