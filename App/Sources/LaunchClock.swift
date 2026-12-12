import Darwin
import Foundation
import OSLog
import QuartzCore

/// Times cold launch against the speed budget: from the moment the process
/// started to the first time Home shows rows with content.
@MainActor
enum LaunchClock {
    private static let log = Logger(subsystem: "io.github.jackellisw.zenmedia", category: "launch")
    private static var reported: Set<String> = []

    /// Logs, once per process, how long after the process started `stage` was reached:
    /// `main` when the app's code first runs, `home-ready` once the frame with Home's rows
    /// is committed, which is after the current run loop pass.
    static func reach(_ stage: String, afterCommit: Bool = false) {
        guard reported.insert(stage).inserted else { return }
        if afterCommit {
            DispatchQueue.main.async { record(stage) }
        } else {
            record(stage)
        }
    }

    private static func record(_ stage: String) {
        OSSignposter(logger: log).emitEvent("LaunchStage", "\(stage, privacy: .public)")
        guard let start = processStart() else { return }
        let ms = (Date().timeIntervalSince1970 - start) * 1000
        log.notice("\(stage, privacy: .public) \(ms, format: .fixed(precision: 1), privacy: .public) ms after process start")
    }

    private static func processStart() -> TimeInterval? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return nil }
        let started = info.kp_proc.p_starttime
        return TimeInterval(started.tv_sec) + TimeInterval(started.tv_usec) / 1_000_000
    }
}

/// Counts late frames while a grid scrolls, for scripts/perf-ui.sh. Off unless the
/// app is launched with `-frame-log`. A frame is late when the main thread hands it
/// over more than half a refresh after it was due; the render server's own misses
/// are not visible from here.
@MainActor
final class FrameMonitor: NSObject {
    static let shared: FrameMonitor? = CommandLine.arguments.contains("-frame-log") ? FrameMonitor() : nil

    private static let log = Logger(subsystem: "io.github.jackellisw.zenmedia", category: "frames")
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var run = Run()

    private struct Run {
        var start: CFTimeInterval = 0
        var frames = 0
        var late = 0
        var lateTime: CFTimeInterval = 0
        var worst: CFTimeInterval = 0
        /// Points scrolled, both ways, so runs that did different amounts of work show it.
        var distance: CGFloat = 0
        var offset: CGFloat?
    }

    var scrolling = false {
        didSet {
            guard scrolling != oldValue else { return }
            if scrolling { begin() } else { end() }
        }
    }

    func scrolled(to offset: CGFloat) {
        if let previous = run.offset { run.distance += abs(offset - previous) }
        run.offset = offset
    }

    private func begin() {
        run = Run(start: CACurrentMediaTime(), offset: run.offset)
        last = 0
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func end() {
        link?.invalidate()
        link = nil
        let s = run
        guard s.frames > 0 else { return }
        let seconds = CACurrentMediaTime() - s.start
        Self.log.notice("""
            grid-scroll \(seconds, format: .fixed(precision: 3), privacy: .public) s \
            frames \(s.frames, privacy: .public) late \(s.late, privacy: .public) \
            hitch-ms \(s.lateTime * 1000, format: .fixed(precision: 1), privacy: .public) \
            worst-ms \(s.worst * 1000, format: .fixed(precision: 1), privacy: .public) \
            distance-pt \(Int(s.distance), privacy: .public)
            """)
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { last = link.timestamp }
        guard last > 0 else { return }
        let interval = link.timestamp - last
        run.frames += 1
        if interval > link.duration * 1.5 {
            run.late += 1
            run.lateTime += interval - link.duration
            run.worst = max(run.worst, interval)
        }
    }
}

/// Times how long a person waits for artwork, for scripts/perf-artwork.sh. Off unless the
/// app is launched with `-artwork-log`. Logs, once a grid stops scrolling, how long after
/// the last scroll every visible cell showed its image, and, for a details page, how long
/// after it appeared its backdrop and logo showed.
@MainActor
final class ArtworkClock: NSObject {
    static let shared: ArtworkClock? = CommandLine.arguments.contains("-artwork-log") ? ArtworkClock() : nil

    private static let log = Logger(subsystem: "io.github.jackellisw.zenmedia", category: "artwork")
    private var lastScroll: CFTimeInterval = 0
    private var lastImage: CFTimeInterval = 0
    private var settle: DispatchWorkItem?
    private var scrolling = false
    private var poll: CADisplayLink?
    private var missing: () -> Int = { 0 }
    private var missingAtStop = 0
    private var detailsOpened: CFTimeInterval = 0

    /// A grid scrolled; `missing` counts its visible cells still without their image.
    func scrolled(missing: @escaping () -> Int) {
        if poll != nil { report(complete: false) }
        if !scrolling { Self.log.notice("grid-scroll-began") }
        scrolling = true
        lastScroll = CACurrentMediaTime()
        self.missing = missing
        settle?.cancel()
        let stopped = DispatchWorkItem { [weak self] in self?.stopped() }
        settle = stopped
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: stopped)
    }

    private func stopped() {
        scrolling = false
        missingAtStop = missing()
        Self.log.notice("grid-scroll-stopped missing \(self.missingAtStop, privacy: .public)")
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        poll = link
        tick()
    }

    @objc private func tick() {
        if missing() == 0 {
            report(complete: true)
        } else if CACurrentMediaTime() - lastScroll > 15 {
            report(complete: false)
        }
    }

    /// A grid cell drew an image that had to load.
    func cellShowedImage() {
        lastImage = CACurrentMediaTime()
    }

    /// Complete: from the last scroll to the last image, zero when every image was there first.
    private func report(complete: Bool) {
        poll?.invalidate()
        poll = nil
        let end = complete ? lastImage : CACurrentMediaTime()
        let ms = max(0, end - lastScroll) * 1000
        Self.log.notice("""
            grid-artwork \(complete ? "complete" : "abandoned", privacy: .public) \
            \(ms, format: .fixed(precision: 0), privacy: .public) ms after scroll \
            missing-at-stop \(self.missingAtStop, privacy: .public) missing \(self.missing(), privacy: .public)
            """)
    }

    func detailsAppeared() {
        detailsOpened = CACurrentMediaTime()
        Self.log.notice("details-opened")
    }

    /// The details page's `role` image ("backdrop", "logo") is on screen.
    func detailsShown(_ role: String) {
        let ms = (CACurrentMediaTime() - detailsOpened) * 1000
        Self.log.notice("details-artwork \(role, privacy: .public) \(ms, format: .fixed(precision: 0), privacy: .public) ms after open")
    }
}
