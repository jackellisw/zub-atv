import Foundation
import ZenCore

/// One account's rebuildable files under `<Caches>/ZenMedia/<storageKey>/`.
/// tvOS may delete any of it when space runs low; sync and artwork loads rebuild it.
public struct CacheDirectory: Sendable {
    public let root: URL

    public init(account: AccountKey, caches: URL = .cachesDirectory) {
        root = caches.appending(components: "ZenMedia", account.storageKey, directoryHint: .isDirectory)
    }

    public var database: URL { root.appending(path: "library.sqlite") }
    public var artwork: URL { root.appending(path: "artwork", directoryHint: .isDirectory) }
    public var themes: URL { root.appending(path: "themes", directoryHint: .isDirectory) }
}
