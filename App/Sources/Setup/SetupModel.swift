import Foundation
import JellyfinKit
import Observation
import ZenCore

/// Finding a server and signing in to it. Quick Connect first; the password is the fallback.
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

    private let signIn: JellyfinSignIn
    private let onSignedIn: (Account) -> Void
    @ObservationIgnored private var work: Task<Void, Never>?

    init(signIn: JellyfinSignIn, notice: String?, onSignedIn: @escaping (Account) -> Void) {
        self.signIn = signIn
        self.notice = notice
        self.onSignedIn = onSignedIn
    }

    /// Lists servers as they answer. Runs for the life of the calling view's task.
    func discover() async {
        discovery = .searching
        for await event in JellyfinSignIn.discover(timeout: .seconds(3)) {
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
        run { [signIn] in
            let server = try await signIn.checkAddress(address)
            self.startQuickConnect(server)
        }
    }

    func usePassword() {
        guard case .quickConnect(let server, _) = screen else { return }
        work?.cancel()
        status = .idle
        screen = .password(server)
    }

    func useQuickConnect() {
        guard case .password(let server) = screen else { return }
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
        run { [signIn] in
            do {
                let account = try await signIn.signIn(to: server, username: username, password: password)
                self.onSignedIn(account)
            } catch JellyfinError.unauthorized {
                self.status = .failed("Wrong username or password.")
            }
        }
    }

    /// Replaces `work` without cancelling it: `connect` calls this from inside its own step.
    private func startQuickConnect(_ server: ServerInfo) {
        status = .idle
        screen = .quickConnect(server, code: nil)
        let states = signIn.quickConnect(to: server)
        work = Task {
            do {
                for try await state in states {
                    switch state {
                    case .waiting(let code): screen = .quickConnect(server, code: code)
                    case .authenticated(let account): onSignedIn(account)
                    }
                }
            } catch JellyfinError.quickConnectDisabled {
                screen = .password(server)
                status = .failed(Format.error(JellyfinError.quickConnectDisabled))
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
