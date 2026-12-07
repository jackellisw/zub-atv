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
    /// Nil means the system default mode.
    private var requested: DisplayCriteria?

    /// Requests `criteria` with video output stopped around the switch: MoltenVK crashes when
    /// the HDMI mode changes while it presents. Returns at once when nothing would change.
    func match(_ criteria: DisplayCriteria?, in window: UIWindow, stopVideo: () -> Void, startVideo: () -> Void) async {
        let manager = window.avDisplayManager
        guard criteria != requested else { return }
        guard manager.isDisplayCriteriaMatchingEnabled else {
            log.info("Match Content is off, display mode left alone")
            return
        }
        self.window = window
        requested = criteria
        log.notice("requesting display mode \(String(describing: criteria), privacy: .public)")
        stopVideo()
        manager.preferredDisplayCriteria = criteria.flatMap { c in
            c.formatDescription().map { AVDisplayCriteria(refreshRate: c.refreshRate, formatDescription: $0) }
        }
        let deadline = ContinuousClock.now + .seconds(6)
        try? await Task.sleep(for: .milliseconds(100))
        while manager.isDisplayModeSwitchInProgress, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        startVideo()
    }

    func restore() {
        guard requested != nil else { return }
        window?.avDisplayManager.preferredDisplayCriteria = nil
        requested = nil
    }
}

private let log = Logger(subsystem: "ZenPlayer", category: "display")
#endif
