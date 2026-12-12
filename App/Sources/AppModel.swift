import Foundation
import JellyfinKit
import Observation
import OSLog
import ZenCache
import ZenCore
import ZenLook

/// Where the app is: reading the stored account, signing in, or browsing.
@Observable @MainActor
final class AppModel {
    enum Phase {
        case launching
        case setup(SetupModel)
        case ready(Session)
    }

    private(set) var phase: Phase = .launching
    /// Presets belong to the Apple TV, not the account, so they outlive sign-out.
    let presets = PresetStore(defaults: .standard)
    /// Which libraries the top bar shows, by library id, kept beside the presets.
    let topBar = TopBarLibraries(defaults: .standard)
    private let accounts = AccountStore()
    @ObservationIgnored private var lastActiveRefresh: ContinuousClock.Instant?
    /// Minimum interval between automatic foreground refreshes so cold launch (which already
    /// kicks off a refresh) and brief Control Center / Siri overlays don't trigger redundant sweeps.
    private static let foregroundRefreshCooldown: Duration = .seconds(30)

    /// Opens the stored account without touching the network, or shows setup.
    func start() {
        guard case .launching = phase else { return }
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-reset") {
            accounts.clear()
            presets.reset()
            topBar.reset()
            Keychain.deleteAll()
            for key in [Session.addonProgressKey, SeerrAccount.addressKey] { UserDefaults.standard.removeObject(forKey: key) }
        }
        // -ZenAccount <Account JSON>: starts signed in, as if that sign-in had just finished. UI tests
        // pass the test server's user and token, so only the sign-in tests go through setup.
        if let index = arguments.firstIndex(of: "-ZenAccount"), arguments.indices.contains(index + 1) {
            do {
                try accounts.save(JSONDecoder().decode(Account.self, from: Data(arguments[index + 1].utf8)))
            } catch {
                Logger.app.error("-ZenAccount: \(error)")
            }
        }
        // -ZenLook <preset id>: starts in that look, so UI tests photograph Home as it launches in it.
        if let index = arguments.firstIndex(of: "-ZenLook"), arguments.indices.contains(index + 1) {
            presets.apply(PresetID(rawValue: arguments[index + 1]))
        }
        #endif
        if let account = accounts.load() { open(account) } else { phase = .setup(makeSetup()) }
    }

    /// The app came back to the foreground.
    func becameActive() {
        guard case .ready(let session) = phase else { return }
        let now = ContinuousClock.now
        if let last = lastActiveRefresh, last.duration(to: now) < Self.foregroundRefreshCooldown {
            return
        }
        lastActiveRefresh = now
        session.refresh()
    }

    /// Ends the session on the server, then forgets the account here. An unreachable
    /// server costs at most the logout's short timeout and never keeps the account.
    func signOut() async {
        guard case .ready(let session) = phase else { return }
        try? await session.server.signOut()
        forget()
    }

    private func forget(notice: String? = nil) {
        guard case .ready(let session) = phase else { return }
        session.close()
        accounts.clear()
        phase = .setup(makeSetup(notice: notice))
    }

    private func open(_ account: Account) {
        do {
            let session = try Session(account: account, device: accounts.device)
            session.onUnauthorized = { [weak self] in self?.forget(notice: "Your sign-in has expired. Sign in again.") }
            phase = .ready(session)
            lastActiveRefresh = .now
            session.refresh()
        } catch {
            phase = .setup(makeSetup(notice: "Couldn't open the library cache: \(error.localizedDescription)"))
        }
    }

    private func makeSetup(notice: String? = nil) -> SetupModel {
        SetupModel(device: accounts.device, notice: notice) { [weak self] account in
            self?.signedIn(account)
        }
    }

    private func signedIn(_ account: Account) {
        do {
            try accounts.save(account)
        } catch {
            // Browsing still works; the next launch asks to sign in again.
            Logger.app.error("could not store the account: \(error)")
        }
        open(account)
    }
}

extension Logger {
    static let app = Logger(subsystem: "io.github.jackellisw.zenmedia", category: "app")
}

/// The small guaranteed store: account metadata and the device id in
/// UserDefaults, the token in the Keychain. Library data and artwork live in
/// Caches, which tvOS may clear.
struct AccountStore: Sendable {
    private static let accountKey = "account"
    private static let deviceKey = "deviceID"

    /// The server ties each token to the device id, so it is generated once and kept.
    var device: ClientDevice {
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: Self.deviceKey) ?? {
            let id = UUID().uuidString
            defaults.set(id, forKey: Self.deviceKey)
            return id
        }()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return ClientDevice(name: "Apple TV", id: id, appVersion: version)
    }

    func load() -> Account? {
        guard var account = metadata(), let token = Keychain.data(account.key.storageKey) else { return nil }
        account.token = String(decoding: token, as: UTF8.self)
        return account
    }

    func save(_ account: Account) throws {
        try Keychain.set(Data(account.token.utf8), for: account.key.storageKey)
        var metadata = account
        metadata.token = ""
        UserDefaults.standard.set(try JSONEncoder().encode(metadata), forKey: Self.accountKey)
    }

    func clear() {
        if let account = metadata() { Keychain.delete(account.key.storageKey) }
        UserDefaults.standard.removeObject(forKey: Self.accountKey)
    }

    private func metadata() -> Account? {
        UserDefaults.standard.data(forKey: Self.accountKey).flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
    }
}
