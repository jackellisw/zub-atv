import Foundation
import JellyfinKit
import Observation
import OSLog
import Security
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
    private let accounts = AccountStore()

    /// Opens the stored account without touching the network, or shows setup.
    func start() {
        guard case .launching = phase else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-reset") {
            accounts.clear()
            presets.reset()
        }
        #endif
        if let account = accounts.load() { open(account) } else { phase = .setup(makeSetup()) }
    }

    /// The app came back to the foreground.
    func becameActive() {
        if case .ready(let session) = phase { session.refresh() }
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
        guard var account = metadata(), let token = Keychain.token(for: account.key) else { return nil }
        account.token = token
        return account
    }

    func save(_ account: Account) throws {
        try Keychain.setToken(account.token, for: account.key)
        var metadata = account
        metadata.token = ""
        UserDefaults.standard.set(try JSONEncoder().encode(metadata), forKey: Self.accountKey)
    }

    func clear() {
        if let account = metadata() { Keychain.deleteToken(for: account.key) }
        UserDefaults.standard.removeObject(forKey: Self.accountKey)
    }

    private func metadata() -> Account? {
        UserDefaults.standard.data(forKey: Self.accountKey).flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
    }
}

private enum Keychain {
    struct Failure: Error { var status: OSStatus }

    static func query(_ key: AccountKey) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Zen Media", kSecAttrAccount: key.storageKey]
    }

    static func token(for key: AccountKey) -> String? {
        var query = query(key)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func setToken(_ token: String, for key: AccountKey) throws {
        deleteToken(for: key)
        var query = query(key)
        query[kSecValueData] = Data(token.utf8)
        query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func deleteToken(for key: AccountKey) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
