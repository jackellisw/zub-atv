import Foundation
import Observation
import SeerrKit
import ZenCore

/// The Seerr sign-in, which Discover, Search's "Not in your library" and requests need.
/// The session (address and cookie) lives in the Keychain under the server account.
/// Sign-in uses Seerr's Quick Connect with the code approved by the app's own Jellyfin
/// session, so nothing is typed; the password is the fallback, and the only way on Emby,
/// which Seerr's Quick Connect does not serve.
@Observable @MainActor
final class SeerrAccount {
    enum State {
        case signedOut(Step)
        /// `name` arrives once Seerr confirms the session.
        case signedIn(SeerrClient, name: String?)
    }

    enum Step: Equatable {
        case idle
        /// Quick Connect is running; `code` once Seerr hands one out.
        case quickConnect(code: String?)
        /// The password form shows, because Quick Connect is unavailable or was declined.
        case password
        case working
    }

    /// The last address that signed in, so the form is filled after a sign-out.
    static let addressKey = "seerrAddress"

    private(set) var state = State.signedOut(.idle)
    private(set) var failure: String?
    var address: String
    var username: String
    var password = ""

    /// Approves a Quick Connect code with the app's Jellyfin session. Nil on Emby: the code
    /// then shows for the user to approve in another Jellyfin app.
    private let approve: (@Sendable (String) async throws -> Void)?
    private let keychainName: String
    @ObservationIgnored private var work: Task<Void, Never>?

    init(account: Account, approve: (@Sendable (String) async throws -> Void)?) {
        self.approve = approve
        keychainName = "seerr.\(account.key.storageKey)"
        username = account.userName
        // Seerr usually runs on the same machine as Jellyfin, on its default port.
        address = UserDefaults.standard.string(forKey: Self.addressKey)
            ?? "http://\(account.baseURL.host() ?? "localhost"):5055"
        if let session = Keychain.value(SeerrSession.self, keychainName) {
            state = .signedIn(SeerrClient(session: session), name: nil)
            work = Task { await confirm() }
        }
    }

    var client: SeerrClient? {
        if case .signedIn(let client, _) = state { client } else { nil }
    }

    /// Runs a Seerr call, signing out when Seerr says the session has ended.
    func call<T: Sendable>(_ body: (SeerrClient) async throws -> T) async throws -> T {
        guard let client else { throw SeerrError.signedOut }
        do {
            return try await body(client)
        } catch SeerrError.signedOut {
            if self.client?.session == client.session { expire() }
            throw SeerrError.signedOut
        }
    }

    func signInWithQuickConnect() {
        guard let url = baseURL() else { return }
        let states = SeerrSignIn(baseURL: url).quickConnect(approve: approve)
        start(.quickConnect(code: nil)) {
            for try await state in states {
                switch state {
                case .waiting(let code): self.state = .signedOut(.quickConnect(code: code))
                case .signedIn(let session): self.signedIn(session)
                }
            }
        }
    }

    func usePassword() {
        work?.cancel()
        failure = nil
        state = .signedOut(.password)
    }

    func signInWithPassword() {
        guard let url = baseURL() else { return }
        let (username, password) = (username, password)
        start(.working) {
            self.signedIn(try await SeerrSignIn(baseURL: url).signIn(username: username, password: password))
        }
    }

    func cancel() {
        work?.cancel()
        state = .signedOut(.idle)
    }

    func signOut() {
        work?.cancel()
        Keychain.delete(keychainName)
        failure = nil
        state = .signedOut(.idle)
    }

    func close() {
        work?.cancel()
    }

    // MARK: Steps

    private func start(_ step: Step, _ body: @escaping @MainActor () async throws -> Void) {
        work?.cancel()
        failure = nil
        state = .signedOut(step)
        work = Task {
            do {
                try await body()
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                failed(error, during: step)
            }
        }
    }

    private func failed(_ error: Error, during step: Step) {
        switch error {
        case SeerrError.quickConnectUnavailable:
            failure = "This Seerr can't sign in with Quick Connect. Use your Jellyfin password instead."
            state = .signedOut(.password)
        case SeerrError.invalidCredentials where step == .working:
            failure = "Seerr didn't accept that username and password."
            state = .signedOut(.password)
        case SeerrError.invalidCredentials:
            failure = "Seerr refused this Jellyfin account. Is Seerr set up with this server?"
            state = .signedOut(.idle)
        default:
            failure = Self.describe(error)
            state = .signedOut(step == .working ? .password : .idle)
        }
    }

    private func signedIn(_ session: SeerrSession) {
        do {
            try Keychain.set(session, for: keychainName)
        } catch {
            failure = "Signed in, but couldn't save the sign-in. You'll need to sign in again next time."
        }
        UserDefaults.standard.set(session.baseURL.absoluteString, forKey: Self.addressKey)
        password = ""
        state = .signedIn(SeerrClient(session: session), name: nil)
        work = Task { await confirm() }
    }

    /// Fills in the user's name, and signs out if the stored session has ended. Seerr being
    /// unreachable keeps the session: it may be back later.
    private func confirm() async {
        guard let user = try? await call({ try await $0.currentUser() }), case .signedIn(let client, _) = state else { return }
        state = .signedIn(client, name: user.displayName)
    }

    private func expire() {
        signOut()
        failure = "Your Seerr sign-in has expired. Sign in again."
    }

    /// `192.168.1.20:5055` or a full URL; plain http when no scheme is given, as Seerr on a home network is.
    private func baseURL() -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if !text.contains("://") { text = "http://" + text }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host()?.isEmpty == false else {
            failure = "That doesn't look like a Seerr address. Try something like 192.168.1.20:5055."
            return nil
        }
        return url
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case SeerrError.signedOut: "Your Seerr sign-in has expired. Sign in again in Settings."
        case SeerrError.requestRefused: "Seerr didn't allow this request. You may have used up your request quota."
        case SeerrError.alreadyRequested: "This has already been requested."
        case SeerrError.http(let status): "Seerr answered with an error (HTTP \(status))."
        case let error as URLError where [.cannotFindHost, .cannotConnectToHost, .timedOut, .dnsLookupFailed].contains(error.code):
            "Couldn't reach Seerr. Check the address and that Seerr is running."
        default: Format.error(error)
        }
    }
}
