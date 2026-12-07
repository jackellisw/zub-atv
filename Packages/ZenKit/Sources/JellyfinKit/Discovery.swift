import Foundation
import Network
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

extension JellyfinSignIn {
    /// Broadcasts Jellyfin's discovery probe on UDP 7359 and reports each server once as it answers.
    public static func discover(timeout: Duration = .seconds(2)) -> AsyncStream<DiscoveryEvent> {
        AsyncStream { continuation in
            let probe = DiscoveryProbe(continuation: continuation)
            let timer = Task {
                try? await Task.sleep(for: timeout)
                probe.finish(.timedOut)
            }
            continuation.onTermination = { _ in
                timer.cancel()
                probe.cancel()
            }
            probe.start()
        }
    }
}

/// One broadcast over a Network framework connection group. Holds the dedupe set and
/// guarantees a single terminal event.
private final class DiscoveryProbe: Sendable {
    private let continuation: AsyncStream<DiscoveryEvent>.Continuation
    private let queue = DispatchQueue(label: "JellyfinKit.discovery")
    private let state = Mutex<(seen: Set<String>, group: NWConnectionGroup?, done: Bool)>(([], nil, false))

    init(continuation: AsyncStream<DiscoveryEvent>.Continuation) { self.continuation = continuation }

    func start() {
        let group: NWConnectionGroup
        do {
            let broadcast = try NWMulticastGroup(for: [.hostPort(host: "255.255.255.255", port: 7359)])
            let parameters = NWParameters.udp
            parameters.allowLocalEndpointReuse = true
            group = NWConnectionGroup(with: broadcast, using: parameters)
        } catch {
            return finish(.unavailable(String(describing: error)))
        }
        state.withLock { $0.group = group }

        group.setReceiveHandler(maximumMessageSize: 64 * 1024, rejectOversizedMessages: true) { [weak self] _, content, _ in
            guard let content, let reply = try? Wire.decode(DiscoveryReplyDTO.self, from: content) else { return }
            self?.found(reply)
        }
        group.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                group.send(content: Data("who is JellyfinServer?".utf8)) { error in
                    if let error { self?.finish(.unavailable(String(describing: error))) }
                }
            case .failed(let error), .waiting(let error):
                self?.finish(.unavailable(String(describing: error)))
            default:
                break
            }
        }
        group.start(queue: queue)
    }

    private func found(_ reply: DiscoveryReplyDTO) {
        guard let url = URL(string: reply.Address) else { return }
        let isNew = state.withLock { !$0.done && $0.seen.insert(reply.Id).inserted }
        if isNew {
            continuation.yield(.found(DiscoveredServer(id: ServerID(rawValue: reply.Id), name: reply.Name ?? reply.Address, url: url)))
        }
    }

    func finish(_ event: DiscoveryEvent) {
        let first = state.withLock { s in
            defer { s.done = true }
            return !s.done
        }
        guard first else { return }
        continuation.yield(event)
        continuation.finish()
        cancel()
    }

    func cancel() {
        state.withLock { $0.group }?.cancel()
    }
}
