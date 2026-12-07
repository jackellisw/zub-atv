import Darwin
import Foundation
import OSLog

/// Times cold launch against the speed budget: from the moment the process
/// started to the first time Home shows rows with content.
@MainActor
enum LaunchClock {
    private static let log = Logger(subsystem: "io.github.jackellisw.zenmedia", category: "launch")
    private static var reported = false

    static func homeShowedContent() {
        guard !reported else { return }
        reported = true
        // After the current run loop pass, so the frame holding the rows has been committed.
        DispatchQueue.main.async {
            OSSignposter(logger: log).emitEvent("HomeReady")
            guard let start = processStart() else { return }
            let ms = (Date().timeIntervalSince1970 - start) * 1000
            log.notice("home-ready \(ms, format: .fixed(precision: 1), privacy: .public) ms after process start")
        }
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
