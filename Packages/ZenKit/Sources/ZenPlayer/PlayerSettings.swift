import Foundation

/// How the player behaves, kept across launches. Settings has no rows for these yet; the
/// options panel changes them.
public struct PlayerSettings: Hashable, Codable, Sendable {
    /// Left and right clicks jump between chapters instead of skipping 10 seconds, in files that have chapters.
    public var clickSkipsChapters = false
    public var zoom = VideoZoom.fit

    public init() {}
}

public typealias PlayerSettingsStore = DefaultsStore<PlayerSettings>

extension DefaultsStore where Value == PlayerSettings {
    public convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, key: "playerSettings", initial: PlayerSettings())
    }
}

/// A value kept in UserDefaults as JSON. A missing or unreadable value starts from `initial`.
@MainActor
public final class DefaultsStore<Value: Codable> {
    public private(set) var value: Value
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults, key: String, initial: Value) {
        self.defaults = defaults
        self.key = key
        value = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } ?? initial
    }

    public func update(_ change: (inout Value) -> Void) {
        change(&value)
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
