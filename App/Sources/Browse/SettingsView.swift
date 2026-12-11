import SwiftUI
import ZenCache
import ZenLook

/// Settings, the way Infuse lays them out: a short list of categories, each opening a page of
/// plain rows with the value on the right and a pane describing the focused row. `path` lives
/// with the tabs, so a change to them (Discover arriving with a Seerr sign-in, a library leaving
/// the top bar) keeps the page open.
struct SettingsView: View {
    @Binding var path: [SettingsRoute]

    var body: some View {
        NavigationStack(path: $path) {
            SettingsPageView(route: .page(.root))
                .navigationDestination(for: SettingsRoute.self) { route in
                    SettingsPageView(route: route)
                }
        }
    }
}

/// The registry: each page's sections and rows, built from the app's state.
struct SettingsPageView: View {
    let route: SettingsRoute
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @Environment(PresetStore.self) private var presets
    @Environment(TopBarLibraries.self) private var topBar
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ThemeMusic.enabledKey) private var themeMusic = true
    @AppStorage(ThemeMusic.volumeKey) private var themeVolume = ThemeVolume.medium
    @AppStorage(DetailsFields.key) private var detailsFields = DetailsFields()

    var body: some View {
        switch route {
        case .page(let page):
            SettingsList(page: page, sections: sections(page))
        case .options(let page, let id):
            if let row = sections(page).lazy.flatMap(\.rows).first(where: { $0.id == id }), case .picker(let picker) = row.kind {
                SettingsOptions(title: row.title, picker: picker)
            }
        case .lookEditor:
            LookEditor()
                .toolbar(.hidden, for: .tabBar)
        }
    }

    private func sections(_ page: SettingsPage) -> [SettingsSection] {
        switch page {
        case .root: root
        case .account: account
        case .look: look
        case .topBar: topBarPage
        case .themeMusic: themeMusicPage
        case .detailsPage: detailsPage
        case .requests: SeerrSettings.sections(session.seerr, discover: session.discover, userName: session.account.userName)
        case .addons: AddonSettings.sections(session.addons)
        case .addon(let id): AddonSettings.sections(session.addons, addon: id, removed: { dismiss() })
        case .about: about
        }
    }

    // MARK: Pages

    private var root: [SettingsSection] {
        [
            SettingsSection(title: "Account", rows: [.page(.account, value: session.account.serverName)]),
            SettingsSection(title: "Appearance", rows: [
                .page(.look, value: presets.active.name),
                .page(.topBar, value: "\(session.libraries.filter(topBar.isShown).count) of \(session.libraries.count) Shown"),
                .page(.themeMusic, value: themeMusic ? themeVolume.rawValue.capitalized : "Off"),
                .page(.detailsPage, value: detailsFields.hidden.isEmpty ? "All Shown" : "\(DetailsField.all.count - detailsFields.hidden.count) of \(DetailsField.all.count) Shown"),
            ]),
            SettingsSection(title: "Sources", rows: [
                .page(.requests, value: session.seerr.client == nil ? "Not Signed In" : "Signed In"),
                .page(.addons, value: session.addons.installed.isEmpty ? "None" : "\(session.addons.installed.count)"),
            ]),
            SettingsSection(title: "About", rows: [.page(.about, value: Self.version)]),
        ]
    }

    private var account: [SettingsSection] {
        [
            SettingsSection(title: "Server", rows: [
                .info("settings.server", "Server", session.account.serverName),
                .info("settings.address", "Address", session.account.baseURL.absoluteString),
                .info("settings.user", "User", session.account.userName),
            ]),
            SettingsSection(title: "Library", rows: [
                .info("settings.sync", "Library", syncDescription, detail: "Zen keeps a copy of your library so pages open at once, and syncs it in the background."),
                .action("settings.syncNow", "Sync Now", detail: "Fetch what's new on the server now.", isEnabled: !isSyncing) { session.refresh() },
            ]),
            SettingsSection(rows: [
                .action("settings.signOut", "Sign Out", detail: "Sign out of \(session.account.serverName). The library copy on this Apple TV is kept.",
                        role: .destructive, confirmation: .init(title: "Sign out of \(session.account.serverName)?", button: "Sign Out")) {
                    Task { await app.signOut() }
                },
            ]),
        ]
    }

    private var look: [SettingsSection] {
        let picker = SettingsRow.Picker(
            value: presets.edits == nil ? presets.active.name : "\(presets.active.name) · Edited",
            options: presets.presets.map { .init(id: "look.preset.\($0.name)", title: $0.name, isSelected: $0.id == presets.activeID) },
            choose: { id in
                if let preset = presets.presets.first(where: { "look.preset.\($0.name)" == id }) { presets.apply(preset.id) }
            }
        )
        return [
            SettingsSection(title: "Preset", rows: [
                SettingsRow(id: "look.preset", title: "Preset", detail: "A whole look in one press: colours, cards, Home and the details page.", kind: .picker(picker)),
                SettingsRow(id: "look.customize", title: "Customize", detail: "Change any part of the look with a live preview, then save it as a preset of your own.",
                            kind: .navigation(value: nil, route: .lookEditor)),
            ]),
        ]
    }

    private var topBarPage: [SettingsSection] {
        [
            SettingsSection(title: "Libraries", rows: session.libraries.map { library in
                .toggle("settings.topBar.\(library.name)", library.name,
                        detail: TopBarLibraries.isShownByDefault(library)
                            ? "Shown in the top bar unless you turn it off."
                            : "Anime libraries start out of the top bar. It's still on Home and in Search.",
                        isOn: Binding { topBar.isShown(library) } set: { topBar.setShown($0, for: library) })
            }),
        ]
    }

    private var themeMusicPage: [SettingsSection] {
        let isOn = Binding {
            themeMusic
        } set: { on in
            themeMusic = on
            if !on { session.themes.silence() }
        }
        let volume = SettingsRow.Picker(
            value: themeVolume.rawValue.capitalized,
            options: [ThemeVolume.low, .medium, .high].map {
                .init(id: "settings.themeVolume.\($0.rawValue)", title: $0.rawValue.capitalized, isSelected: $0 == themeVolume)
            },
            choose: { id in
                guard let level = ThemeVolume(rawValue: String(id.dropFirst("settings.themeVolume.".count))) else { return }
                themeVolume = level
                session.themes.volumeChanged()
            }
        )
        return [
            SettingsSection(title: "Playback", rows: [
                .toggle("settings.themeMusic", "Theme Music", detail: "Play a title's theme song on its pages, faded in, and stop it when you leave.", isOn: isOn),
                SettingsRow(id: "settings.themeVolume", title: "Volume", detail: "How loud theme songs play, each level 6 dB apart.", kind: .picker(volume)),
            ]),
        ]
    }

    private var detailsPage: [SettingsSection] {
        func row(_ field: DetailsField) -> SettingsRow {
            .toggle("settings.details.\(field.key)", field.title, isOn: Binding {
                detailsFields.shows(field)
            } set: { on in
                if on != detailsFields.shows(field) { detailsFields.toggle(field) }
            })
        }
        return [
            SettingsSection(title: "Facts", rows: DetailsFact.allCases.map { row(.fact($0)) }),
            SettingsSection(title: "Ratings", rows: RatingSource.allCases.map { row(.rating($0)) }),
            SettingsSection(title: "File", rows: [row(.file)]),
        ]
    }

    private var about: [SettingsSection] {
        [SettingsSection(title: "Zen Media", rows: [.info("settings.version", "Version", Self.version)])]
    }

    // MARK: Helpers

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    private var isSyncing: Bool {
        if case .syncing = session.syncState { true } else { false }
    }

    private var syncDescription: String {
        switch session.syncState {
        case .syncing(let progress):
            let place = progress.library.map { " \($0)" } ?? ""
            return "Syncing\(place)… \(progress.itemsSynced) items"
        case .failed(let error):
            return "Last sync failed. \(Format.error(error))"
        case .idle:
            guard let date = session.lastSynced else { return "Not synced yet" }
            return "Synced \(date.formatted(.relative(presentation: .named)))"
        }
    }
}
