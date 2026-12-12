#if os(tvOS)
import Foundation
import Libmpv

/// libmpv's C client API in Swift types. libmpv is thread-safe except `mpv_wait_event`,
/// which only `MPVEngine` calls, on the main actor.
final class MPVHandle: @unchecked Sendable {
    private let raw: OpaquePointer

    init?() {
        guard let raw = mpv_create() else { return nil }
        self.raw = raw
    }

    @discardableResult
    func setOption(_ name: String, _ value: String) -> Int32 { mpv_set_option_string(raw, name, value) }

    @discardableResult
    func setOption(_ name: String, int64 value: Int64) -> Int32 {
        var value = value
        return mpv_set_option(raw, name, MPV_FORMAT_INT64, &value)
    }

    func initialize() -> Int32 { mpv_initialize(raw) }

    func requestLogMessages(minLevel: String) { mpv_request_log_messages(raw, minLevel) }

    func observe(_ name: String, _ format: mpv_format, userdata: UInt64 = 0) {
        mpv_observe_property(raw, userdata, name, format)
    }

    func setWakeup(_ context: UnsafeMutableRawPointer, _ callback: @convention(c) (UnsafeMutableRawPointer?) -> Void) {
        mpv_set_wakeup_callback(raw, callback, context)
    }

    /// Runs on mpv's core thread; failures arrive as `MPV_EVENT_COMMAND_REPLY`.
    func command(_ args: [String]) {
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
        defer { cargs.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        mpv_command_async(raw, 0, &cargs)
    }

    func string(_ name: String) -> String? {
        guard let value = mpv_get_property_string(raw, name) else { return nil }
        defer { mpv_free(value) }
        return String(cString: value)
    }

    func strings(_ names: [String]) -> [String: String] {
        names.reduce(into: [:]) { values, name in values[name] = string(name) }
    }

    /// The next queued event, or nil when the queue is empty.
    func nextEvent() -> mpv_event? {
        guard let event = mpv_wait_event(raw, 0)?.pointee, event.event_id != MPV_EVENT_NONE else { return nil }
        return event
    }

    func destroy() { mpv_terminate_destroy(raw) }

    static func errorString(_ code: Int32) -> String { String(cString: mpv_error_string(code)) }
}
#endif
