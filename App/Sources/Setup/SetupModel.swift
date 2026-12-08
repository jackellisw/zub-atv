import EmbyKit
import Foundation
import JellyfinKit
import Observation
import ZenCore

/// Finding a Jellyfin or Emby server and signing in to it. Jellyfin offers Quick Connect
/// first with the password as the fallback; Emby only takes a password.
@Observable @MainActor
final class SetupModel {
    enum Screen: Equatable {
        case findServer
        /// `code` is nil until the server hands one out.
        case quickConnect(ServerInfo, code: String?)
        case password(ServerInfo)
    }

    enum Status: Equatable {
        case idle
        case working
        case failed(String)
    }

    enum Discovery: Equatable {
        case searching
        case finished
        /// This network does not allow a broadcast; typing the address still works.
        case unavailable
    }

    private(set) var screen = Screen.findServer
    private(set) var status = Status.idle
    private(set) var discovery = Discovery.searching
    private(set) var servers: [DiscoveredServer] = []
    var address = ""
    var username = ""
    var password = ""
    /// Why setup is showing, when it is not the first launch (an expired sign-in).
    let notice: String?

    private let device: ClientDevice
    private let onSignedIn: (Account) -> Void
    @ObservationIgnored private var work: Task<Void, Never>?

    init(device: ClientDevice, notice: String?, onSignedIn: @escaping (Account) -> Void) {
        self.device = device
        self.notice = notice
        self.onSignedIn = onSignedIn
    }

    /// Lists servers as they answer. Runs for the life of the calling view's task.
    func discover() async {
        discovery = .searching
        for await event in ServerFinder.discover(timeout: .seconds(3)) {
            switch event {
            case .found(let server) where !servers.contains(server): servers.append(server)
            case .found: break
            case .timedOut: discovery = .finished
            case .unavailable: discovery = .unavailable
            }
        }
    }

    func connect(to address: String) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return }
        run { [device] in
            let server = try await ServerFinder.checkAddress(address, device: device)
            if server.kind == .jellyfin {
                self.startQuickConnect(server)
            } else {
                self.screen = .password(server)
            }
        }
    }

    func usePassword() {
        guard case .quickConnect(let server, _) = screen else { return }
        work?.cancel()
        status = .idle
        screen = .password(server)
    }

    func useQuickConnect() {
        guard case .password(let server) = screen, server.kind == .jellyfin else { return }
        work?.cancel()
        startQuickConnect(server)
    }

    func back() {
        work?.cancel()
        status = .idle
        screen = .findServer
    }

    func submitPassword() {
        guard case .password(let server) = screen, !username.isEmpty else { return }
        let (username, password) = (username, password)
        run { [device] in
            do {
                let account = try await Self.signIn(to: server, username: username, password: password, device: device)
                self.onSignedIn(account)
            } catch MediaBrowserError.unauthorized {
                self.status = .failed("Wrong username or password.")
            }
        }
    }

    private static func signIn(to server: ServerInfo, username: String, password: String, device: ClientDevice) async throws -> Account {
        switch server.kind {
        case .jellyfin: try await JellyfinSignIn(device: device).signIn(to: server, username: username, password: password)
        case .emby: try await EmbySignIn(device: device).signIn(to: server, username: username, password: password)
        case .plex: throw MediaBrowserError.wrongServer(server.url)
        }
    }

    /// Replaces `work` without cancelling it: `connect` calls this from inside its own step.
    private func startQuickConnect(_ server: ServerInfo) {
        status = .idle
        screen = .quickConnect(server, code: nil)
        let states = JellyfinSignIn(device: device).quickConnect(to: server)
        work = Task {
            do {
                for try await state in states {
                    switch state {
                    case .waiting(let code): screen = .quickConnect(server, code: code)
                    case .authenticated(let account): onSignedIn(account)
                    }
                }
            } catch MediaBrowserError.quickConnectDisabled {
                screen = .password(server)
                status = .failed(Format.error(MediaBrowserError.quickConnectDisabled))
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed(Format.error(error))
            }
        }
    }

    /// Runs one step, showing progress and then any error in plain words.
    private func run(_ step: @escaping @MainActor () async throws -> Void) {
        work?.cancel()
        status = .working
        work = Task {
            do {
                try await step()
                if status == .working { status = .idle }
            } catch {
                // A cancelled request can surface as URLError.cancelled; the user has moved on.
                guard !Task.isCancelled else { return }
                status = .failed(Format.error(error))
            }
        }
    }
}
