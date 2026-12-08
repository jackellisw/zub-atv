import AddonKit
import Foundation
import Observation
import ZenCore

/// The installed Stremio addons, in the order their streams are offered. The list lives in
/// the Keychain because an addon's link carries the debrid key in its path.
@Observable @MainActor
final class AddonLibrary {
    private(set) var installed: [InstalledAddon]
    private(set) var installing = false
    private(set) var failure: String?
    /// The link being typed or pasted from the iPhone.
    var link = ""

    let client = AddonClient()
    private let keychainName: String

    init(account: Account) {
        keychainName = "addons.\(account.key.storageKey)"
        installed = Keychain.value([InstalledAddon].self, keychainName) ?? []
    }

    func install() {
        let link = link
        guard !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !installing else { return }
        installing = true
        failure = nil
        Task {
            defer { installing = false }
            do {
                installed.install(try await client.install(link: link))
                save()
                self.link = ""
            } catch {
                failure = (error as? AddonError)?.errorDescription ?? Format.error(error)
            }
        }
    }

    func remove(_ id: InstalledAddon.ID) {
        installed.removeAll { $0.id == id }
        save()
    }

    func move(_ id: InstalledAddon.ID, by offset: Int) {
        installed.move(id, by: offset)
        save()
    }

    /// Every playable stream for `content`, in addon order and then each addon's own order.
    func streams(for content: ContentID) async -> [AddonStream] {
        await client.streams(for: content, from: installed)
    }

    private func save() {
        do {
            try Keychain.set(installed, for: keychainName)
        } catch {
            failure = "Couldn't save the addon list. It will be back to the old list next launch."
        }
    }
}
