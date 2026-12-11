import Foundation
import Observation
import ZenCore

/// Which libraries have a section in the top bar. Anime libraries start hidden and every other
/// library shown; a person's choice for a library, kept by its id, overrides that. A hidden
/// library is still reached from Home's rows and from Search.
@Observable @MainActor
public final class TopBarLibraries {
    /// Shown or hidden, by library id: only the libraries someone has changed.
    public private(set) var choices: [String: Bool]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String

    public init(defaults: UserDefaults, key: String = "topBarLibraries") {
        self.defaults = defaults
        self.key = key
        choices = defaults.dictionary(forKey: key) as? [String: Bool] ?? [:]
    }

    public func isShown(_ library: Library) -> Bool {
        choices[library.id.rawValue] ?? Self.isShownByDefault(library)
    }

    public func setShown(_ shown: Bool, for library: Library) {
        choices[library.id.rawValue] = shown
        defaults.set(choices, forKey: key)
    }

    /// Back to every library at its default.
    public func reset() {
        choices = [:]
        defaults.removeObject(forKey: key)
    }

    /// Anime libraries ("Anime", "Anime Shows") start out of the top bar.
    public static func isShownByDefault(_ library: Library) -> Bool {
        !library.name.localizedCaseInsensitiveContains("anime")
    }
}
