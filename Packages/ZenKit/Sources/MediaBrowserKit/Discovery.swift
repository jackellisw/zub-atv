import Darwin
import Foundation
import Synchronization
import ZenCore

public struct DiscoveredServer: Hashable, Sendable {
    public var id: ServerID
    public var name: String
    public var url: URL
    public init(id: ServerID, name: String, url: URL) { self.id = id; self.name = name; self.url = url }
}

/// What LAN discovery reports. The stream ends after `.timedOut` or `.unavailable`.
public enum DiscoveryEvent: Hashable, Sendable {
    case found(DiscoveredServer)
    case timedOut
    /// Broadcasting is not possible here, for example without the multicast entitlement
    /// or local network permission. The app falls back to typing the address.
    case unavailable(String)
}

extension SignInCore {
    /// Broadcasts the dialect's discovery probe on UDP 7359 and reports each server once as it answers.
    package static func discover(_ dialect: Dialect, timeout: Duration) -> AsyncStream<DiscoveryEvent> {
        AsyncStream { continuation in
            let probe = DiscoveryProbe(message: dialect.discoveryProbe, continuation: continuation)
            let timer = Task {
                try? await Task.sleep(for: timeout)
                probe.finish(.timedOut)
            }
            continuation.onTermination = { _ in
                timer.cancel()
                probe.finish(nil)
            }
            probe.start()
        }
    }
}

/// One broadcast and its replies. A BSD socket, because Network framework cannot send
/// a broadcast: `NWMulticastGroup` rejects broadcast addresses (EINVAL) and `NWConnection`
/// has no SO_BROADCAST (EACCES), and a connected UDP flow would drop the unicast replies.
private final class DiscoveryProbe: Sendable {
    private struct State {
        var seen: Set<String> = []
        var source: (any DispatchSourceRead)?
        var done = false
    }

    private let message: String
    private let continuation: AsyncStream<DiscoveryEvent>.Continuation
    private let state = Mutex(State())

    init(message: String, continuation: AsyncStream<DiscoveryEvent>.Continuation) {
        self.message = message; self.continuation = continuation
    }

    func start() {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return fail("socket") }
        var on: Int32 = 1
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(7359).bigEndian
        address.sin_addr.s_addr = INADDR_BROADCAST
        let probe = Array(message.utf8)
        let sent = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { target in
                setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
                    && fcntl(fd, F_SETFL, O_NONBLOCK) == 0
                    && sendto(fd, probe, probe.count, 0, target, socklen_t(MemoryLayout<sockaddr_in>.size)) == probe.count
            }
        }
        guard sent else {
            let reason = String(cString: strerror(errno))
            close(fd)
            return fail(reason)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "MediaBrowserKit.discovery"))
        source.setEventHandler { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = recv(fd, &buffer, buffer.count, 0)
                guard count > 0 else { return }
                self?.received(Data(buffer[..<count]))
            }
        }
        source.setCancelHandler { close(fd) }
        let alreadyDone = state.withLock { state in
            if !state.done { state.source = source }
            return state.done
        }
        if alreadyDone { close(fd) } else { source.resume() }
    }

    private func received(_ data: Data) {
        guard let reply = try? Wire.decode(DiscoveryReplyDTO.self, from: data), let url = URL(string: reply.Address) else { return }
        let isNew = state.withLock { !$0.done && $0.seen.insert(reply.Id).inserted }
        if isNew {
            continuation.yield(.found(DiscoveredServer(id: ServerID(rawValue: reply.Id), name: reply.Name ?? reply.Address, url: url)))
        }
    }

    private func fail(_ reason: String) { finish(.unavailable(reason)) }

    /// Ends discovery once; `nil` when the consumer went away and wants no event.
    func finish(_ event: DiscoveryEvent?) {
        let source: (any DispatchSourceRead)?? = state.withLock { state in
            guard !state.done else { return .none }
            state.done = true
            defer { state.source = nil }
            return .some(state.source)
        }
        guard case .some(let source) = source else { return }
        source?.cancel()
        if let event { continuation.yield(event) }
        continuation.finish()
    }
}
