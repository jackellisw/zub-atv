import SwiftUI
import UIKit
import ZenCore
import ZenPlayer

/// The full-screen player. Present it with a session; it calls `onDismiss` once, when the
/// viewer exits or the last source ends, with where playback stopped.
struct PlayerScreen: UIViewControllerRepresentable {
    /// Runs once, in `makeUIViewController`: SwiftUI rebuilds this struct on every parent
    /// update, and each engine holds a whole mpv instance or AVPlayer.
    private let makeController: @MainActor () -> PlayerController
    private let onDismiss: (PlaybackEnd) -> Void

    init(
        session: PlaybackSession,
        engine: @autoclosure @escaping @MainActor () -> SwitchingEngine = SwitchingEngine(),
        preferences: TrackPreferencesStore = TrackPreferencesStore(),
        settings: PlayerSettingsStore = PlayerSettingsStore(),
        onDismiss: @escaping (PlaybackEnd) -> Void
    ) {
        makeController = { PlayerController(
            session: session, engine: engine(), preferences: preferences, settings: settings
        ) }
        self.onDismiss = onDismiss
    }

    /// For a controller built elsewhere, as the debug entry does to script it.
    init(controller: PlayerController, onDismiss: @escaping (PlaybackEnd) -> Void) {
        makeController = { controller }
        self.onDismiss = onDismiss
    }

    func makeUIViewController(context: Context) -> PlayerViewController {
        PlayerViewController(controller: makeController(), onDismiss: onDismiss)
    }

    func updateUIViewController(_ controller: PlayerViewController, context: Context) {
        controller.onDismiss = onDismiss
    }
}

/// Hosts the video and the SwiftUI controls, and turns Siri Remote presses and touch-surface
/// swipes into `RemoteInput`. While the options panel is open, arrows and select go to its
/// tabs and rows through the focus engine instead.
final class PlayerViewController: UIViewController {
    private let controller: PlayerController
    fileprivate(set) var onDismiss: (PlaybackEnd) -> Void
    /// Holds focus while the options panel does not, so remote presses reach this controller. It stays
    /// focusable throughout: a focus update only moves focus when this controller already
    /// holds it, so taking focus away first would strand it.
    private let anchor = FocusAnchor()
    private lazy var overlay = UIHostingController(rootView: PlayerOverlay(
        controller: controller,
        modeChanged: { [weak self] in self?.modeChanged() },
        ended: { [weak self] end in self?.onDismiss(end) }
    ))
    private var panAxis: PanAxis?

    private enum PanAxis { case horizontal, vertical }

    init(controller: PlayerController, onDismiss: @escaping (PlaybackEnd) -> Void) {
        self.controller = controller
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        for subview in [controller.engine.videoView, anchor] {
            subview.frame = view.bounds
            subview.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(subview)
        }

        addChild(overlay)
        overlay.view.frame = view.bounds
        overlay.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.view.backgroundColor = .clear
        view.addSubview(overlay.view)
        overlay.didMove(toParent: self)

        // The full-screen cover the player is presented in dismisses it on Back with a press
        // gesture of its own, whatever this controller does with the press. A Back gesture
        // closer to focus wins over it, and only the views holding focus see the press.
        for holder in [anchor, overlay.view!] {
            let back = UITapGestureRecognizer(target: self, action: #selector(backPressed))
            back.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
            holder.addGestureRecognizer(back)
        }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        view.addGestureRecognizer(pan)

        // Start playback immediately on view load instead of waiting for SwiftUI `.task` after
        // the full-screen cover transition finishes. `start()` is idempotent.
        controller.start()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        // Dismissed from outside: still report where playback stopped.
        controller.exit()
    }

    // MARK: Focus

    private var panelOpen: Bool {
        if case .panel = controller.controls.mode { true } else { false }
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        panelOpen ? [overlay] : [anchor]
    }

    /// While the panel is open, arrows cannot move focus out of it. A programmatic update may
    /// still leave focus on the anchor, which keeps the next request in reach.
    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        !(panelOpen && context.nextFocusedView === anchor && !context.focusHeading.isEmpty)
    }

    /// Called when the panel opens or closes.
    private func modeChanged() {
        view.gestureRecognizers?.forEach { $0.isEnabled = !panelOpen }
        moveFocus(attempt: 0)
    }

    /// SwiftUI makes the panel's tabs focusable a little after they appear, and an update
    /// before then finds nothing and leaves focus on the anchor. So ask until focus is where
    /// the mode wants it, for half a second at most.
    private func moveFocus(attempt: Int) {
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        guard panelOpen, !focusIsInOverlay, attempt < 15 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in self?.moveFocus(attempt: attempt + 1) }
    }

    private var focusIsInOverlay: Bool {
        guard let item = view.window?.windowScene?.focusSystem?.focusedItem else { return false }
        return overlay.contains(item)
    }

    // MARK: Presses

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.filter { press in
            guard let input = input(for: press.type) else { return true }
            if input != .menu { controller.handle(input) }
            return false
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    /// Menu arrives here, once per click, instead of in `pressesBegan`.
    @objc private func backPressed() {
        controller.handle(.menu)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = released(presses)
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = released(presses)
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    /// Select, left and right act on release: a click toggles pause or skips, a hold ends double
    /// speed or commits its scrub. Returns the presses left to UIKit.
    private func released(_ presses: Set<UIPress>) -> Set<UIPress> {
        presses.filter { press in
            let input = input(for: press.type)
            if input == .select || input == .left || input == .right { controller.handle(.released) }
            return input == nil
        }
    }

    /// Nil leaves the press to the focus engine. Menu is always ours: left to UIKit it
    /// would dismiss whatever presented the player, or leave the app.
    private func input(for type: UIPress.PressType) -> RemoteInput? {
        switch type {
        case .menu: .menu
        case .playPause: .playPause
        case _ where panelOpen: nil
        case .select: .select
        case .leftArrow: .left
        case .rightArrow: .right
        case .upArrow: .up
        case .downArrow: .down
        default: nil
        }
    }

    // MARK: Touch surface

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: view)
        switch pan.state {
        case .began:
            panAxis = nil
            controller.handle(.touched)
        case .changed:
            if panAxis == nil, hypot(translation.x, translation.y) > 40 {
                if abs(translation.x) > abs(translation.y) {
                    panAxis = .horizontal
                    controller.handle(.scrubBegan)
                } else {
                    panAxis = .vertical
                    if translation.y > 0 { controller.handle(.down) }
                }
            }
            if panAxis == .horizontal {
                controller.handle(.scrubMoved(Double(translation.x / max(view.bounds.width, 1))))
            }
        default:
            panAxis = nil
        }
    }
}

private final class FocusAnchor: UIView {
    override var canBecomeFocused: Bool { true }
}
