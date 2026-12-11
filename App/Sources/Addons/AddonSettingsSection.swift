import AddonKit
import SwiftUI

/// Settings → Addons: the installed Stremio addons in stream order, each opening a page to move
/// or remove it, and installing one from a link (typed on the TV or sent from the iPhone's keyboard).
@MainActor
enum AddonSettings {
    static func sections(_ addons: AddonLibrary) -> [SettingsSection] {
        var sections: [SettingsSection] = []
        if !addons.installed.isEmpty {
            sections.append(SettingsSection(title: "Installed", rows: addons.installed.map { addon in
                SettingsRow(id: "addons.installed.\(addon.id)", title: addon.name, detail: summary(addon),
                            kind: .navigation(value: "Version \(addon.manifest.version)", route: .page(.addon(addon.id))))
            }))
        }
        let canInstall = !addons.installing && !addons.link.trimmingCharacters(in: .whitespaces).isEmpty
        sections.append(SettingsSection(title: "Install", rows: [
            SettingsRow(id: "addons.link", title: "Link", detail: "The addon's link, ending in manifest.json.", kind: .text(.init(
                text: Binding { addons.link } set: { addons.link = $0 }, prompt: "https://…/manifest.json", contentType: .URL,
                keyboard: .URL, submit: { addons.install() }
            ))),
            .action("addons.install", addons.installing ? "Installing…" : "Install", isEnabled: canInstall) { addons.install() },
        ], footer: addons.failure.map { .init(text: $0, id: "addons.error") }))
        return sections
    }

    /// One addon's page. `removed` leaves the page once the addon is gone.
    static func sections(_ addons: AddonLibrary, addon id: String, removed: @escaping () -> Void) -> [SettingsSection] {
        guard let index = addons.installed.firstIndex(where: { $0.id == id }) else { return [] }
        let addon = addons.installed[index]
        return [
            SettingsSection(title: addon.name, rows: [
                .info("addon.version", "Version", addon.manifest.version),
                .info("addon.kinds", "Streams For", kinds(addon.manifest).isEmpty ? "—" : kinds(addon.manifest)),
            ]),
            SettingsSection(title: "Order", rows: [
                .action("addon.moveUp", "Move Up", detail: "Try this addon's streams earlier.", isEnabled: index > 0) { addons.move(id, by: -1) },
                .action("addon.moveDown", "Move Down", detail: "Try this addon's streams later.", isEnabled: index < addons.installed.count - 1) {
                    addons.move(id, by: 1)
                },
            ]),
            SettingsSection(rows: [
                .action("addon.remove", "Remove", role: .destructive, confirmation: .init(
                    title: "Remove \(addon.name)?", button: "Remove", message: "To add it back you'll need its link again, including any key in it."
                )) {
                    addons.remove(id)
                    removed()
                },
            ]),
        ]
    }

    private static func summary(_ addon: InstalledAddon) -> String {
        ["Version \(addon.manifest.version)", kinds(addon.manifest)].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    /// "Movies, Shows": what the addon has streams for.
    private static func kinds(_ manifest: AddonManifest) -> String {
        var seen: [String] = []
        for type in manifest.resources.filter({ $0.name == "stream" }).flatMap({ $0.types ?? manifest.types }) where !seen.contains(type) {
            seen.append(type)
        }
        return seen.map { type in
            switch type {
            case "movie": "Movies"
            case "series": "Shows"
            default: type.capitalized
            }
        }.joined(separator: ", ")
    }
}
