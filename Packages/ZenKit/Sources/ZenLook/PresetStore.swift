import Foundation
import Observation

/// The built-in and saved presets, which one is active, and unsaved changes to
/// it. Everything lives in one small JSON value in UserDefaults, the store tvOS
/// guarantees to keep; every change writes it. Nothing here touches the network.
@Observable @MainActor
public final class PresetStore {
    public private(set) var custom: [Preset]
    public private(set) var activeID: PresetID
    /// The active preset with the options changed since it was applied or saved; nil when unchanged.
    public private(set) var edits: Preset?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String

    public init(defaults: UserDefaults, key: String = "look") {
        self.defaults = defaults
        self.key = key
        let saved = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        custom = saved?.custom ?? []
        activeID = saved?.active ?? Preset.zen.id
        edits = saved?.edits
        if preset(activeID) == nil { activeID = Preset.zen.id }
        if edits?.id != activeID { edits = nil }
    }

    public var presets: [Preset] { Preset.builtIns + custom }
    public var active: Preset { preset(activeID) ?? .zen }
    /// What the app shows: the active preset with any unsaved changes.
    public var look: Preset { edits ?? active }

    public func preset(_ id: PresetID) -> Preset? {
        presets.first { $0.id == id }
    }

    public func apply(_ id: PresetID) {
        guard preset(id) != nil else { return }
        activeID = id
        edits = nil
        save()
    }

    /// Changes options of the current look. The change shows at once and is kept
    /// across launches; it joins a preset only when saved.
    public func edit(_ change: (inout Preset) -> Void) {
        var look = look
        change(&look)
        look.id = activeID
        look.name = active.name
        edits = look == active ? nil : look
        save()
    }

    /// Writes the unsaved changes into the active preset. Built-ins are read-only.
    public func saveEdits() {
        guard let edits, let index = custom.firstIndex(where: { $0.id == edits.id }) else { return }
        custom[index] = edits
        self.edits = nil
        save()
    }

    public func discardEdits() {
        edits = nil
        save()
    }

    /// Saves the current look, changes included, as a new preset and makes it active.
    @discardableResult
    public func saveAsNew(named name: String) -> PresetID {
        var preset = look
        preset.id = PresetID(rawValue: UUID().uuidString)
        preset.name = uniqueName(name)
        custom.append(preset)
        activeID = preset.id
        edits = nil
        save()
        return preset.id
    }

    /// A saved copy of `id`, named "<name> Copy", made active so it can be edited.
    @discardableResult
    public func copy(_ id: PresetID) -> PresetID? {
        guard let source = preset(id) else { return nil }
        apply(id)
        return saveAsNew(named: "\(source.name) Copy")
    }

    public func rename(_ id: PresetID, to name: String) {
        guard let index = custom.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != custom[index].name else { return }
        custom[index].name = uniqueName(trimmed, excluding: id)
        if activeID == id { edits?.name = custom[index].name }
        save()
    }

    /// Deletes a saved preset. Deleting the active one goes back to Zen.
    public func delete(_ id: PresetID) {
        guard custom.contains(where: { $0.id == id }) else { return }
        custom.removeAll { $0.id == id }
        if activeID == id {
            activeID = Preset.zen.id
            edits = nil
        }
        save()
    }

    /// Back to Zen with no saved presets.
    public func reset() {
        custom = []
        activeID = Preset.zen.id
        edits = nil
        defaults.removeObject(forKey: key)
    }

    /// `name`, trimmed, with " 2", " 3"… added if another preset already has it.
    func uniqueName(_ name: String, excluding id: PresetID? = nil) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "My Look" : trimmed
        let taken = Set(presets.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    private func save() {
        let saved = Saved(active: activeID, custom: custom, edits: edits)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: key) }
    }
}

/// The stored form. A saved preset that no longer decodes is dropped, not the whole store.
private struct Saved: Codable {
    var active: PresetID
    var custom: [Preset]
    var edits: Preset?

    init(active: PresetID, custom: [Preset], edits: Preset?) {
        self.active = active
        self.custom = custom
        self.edits = edits
    }

    private enum CodingKeys: String, CodingKey { case version = "v", active, custom, edits }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        active = c.lenient(.active) ?? Preset.zen.id
        custom = (c.lenient(.custom) as [Lenient<Preset>]? ?? []).compactMap(\.value)
        edits = c.lenient(.edits)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Preset.version, forKey: .version)
        try c.encode(active, forKey: .active)
        try c.encode(custom, forKey: .custom)
        try c.encodeIfPresent(edits, forKey: .edits)
    }
}

private struct Lenient<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: any Decoder) throws { value = try? T(from: decoder) }
}
