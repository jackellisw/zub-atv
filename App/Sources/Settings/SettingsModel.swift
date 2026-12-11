import SwiftUI

/// Settings is a registry: each page is a list of sections, each a heading over rows, and a row's
/// kind says what it shows on the right and what Select does. Pages build their rows in
/// `SettingsPageView`; `SettingsList` draws any page the same way.
enum SettingsPage: Hashable {
    /// The categories, each opening a page of its own.
    case root
    case account, look, topBar, themeMusic, detailsPage, requests, addons, about
    /// One installed addon, by its id.
    case addon(String)

    var title: String {
        switch self {
        case .root: "Settings"
        case .account: "Account"
        case .look: "Look"
        case .topBar: "Top Bar"
        case .themeMusic: "Theme Music"
        case .detailsPage: "Details Page"
        case .requests: "Requests"
        case .addons: "Addons"
        case .about: "About"
        case .addon: "Addon"
        }
    }

    var symbol: String {
        switch self {
        case .root: "gearshape"
        case .account: "person.crop.circle"
        case .look: "paintpalette"
        case .topBar: "menubar.rectangle"
        case .themeMusic: "music.note"
        case .detailsPage: "list.bullet.rectangle"
        case .requests: "sparkles"
        case .addons: "puzzlepiece.extension"
        case .about: "info.circle"
        case .addon: "puzzlepiece.extension"
        }
    }

    /// What the page holds, for the description pane.
    var summary: String {
        switch self {
        case .root: "Choose a category."
        case .account: "The server and user you're signed in as, the library sync, and signing out."
        case .topBar: "The libraries with a section in the top bar. Anime libraries start hidden; a hidden library is still on Home and in Search."
        case .look: "Apply a preset in one press, or customise colours, cards, Home rows and grids with a live preview."
        case .themeMusic: "A show's or movie's theme song plays quietly while you browse its pages."
        case .detailsPage: "The facts, rating sources and file details a title's page shows. Everything starts on."
        case .requests: "Sign in to Seerr for Discover, requests, and search beyond your library."
        case .addons: "Streams for titles your server doesn't have. Play starts the first stream of the first addon that has one."
        case .about: "This app's version."
        case .addon: "Addons are tried in order, top first."
        }
    }
}

/// Where a row leads within Settings' navigation stack.
enum SettingsRoute: Hashable {
    case page(SettingsPage)
    /// A picker row's choices, on a page of their own.
    case options(SettingsPage, row: String)
    case lookEditor
}

struct SettingsSection: Identifiable {
    /// Drawn small and uppercase above the rows; nil for none.
    var title: String?
    var rows: [SettingsRow]
    /// A line under the rows: an error, say.
    var footer: Footer?

    var id: String { title ?? rows.first?.id ?? "" }

    struct Footer {
        let text: String
        let id: String
        var isWarning = true
    }
}

struct SettingsRow: Identifiable {
    /// The row's accessibility identifier, and its identity on the page.
    let id: String
    let title: String
    /// Shown in the description pane while the row has focus.
    var detail: String?
    let kind: Kind

    enum Kind {
        /// On or Off on the right; Select flips it.
        case toggle(Binding<Bool>)
        /// The chosen option on the right; Select opens the options on a page of their own.
        case picker(Picker)
        /// An optional value on the right and a chevron; Select opens `route`.
        case navigation(value: String?, route: SettingsRoute)
        /// Select runs it, after asking first when it has a confirmation.
        case action(Action)
        /// Text typed with the tvOS keyboard.
        case text(TextEntry)
        /// A value to read; Select does nothing.
        case info(String)
    }

    struct Picker {
        let value: String
        let options: [Option]
        let choose: (Option.ID) -> Void

        struct Option: Identifiable {
            /// Also the option row's accessibility identifier.
            let id: String
            let title: String
            let isSelected: Bool
        }
    }

    struct Action {
        var role: ButtonRole?
        var isEnabled = true
        var confirmation: Confirmation?
        let perform: () -> Void
    }

    struct Confirmation {
        let title: String
        let button: String
        var message: String?
    }

    struct TextEntry {
        let text: Binding<String>
        let prompt: String
        var isSecure = false
        var contentType: UITextContentType?
        var keyboard: UIKeyboardType = .default
        var submit: (() -> Void)?
    }
}

extension SettingsRow {
    static func toggle(_ id: String, _ title: String, detail: String? = nil, isOn: Binding<Bool>) -> SettingsRow {
        SettingsRow(id: id, title: title, detail: detail, kind: .toggle(isOn))
    }

    static func page(_ page: SettingsPage, value: String? = nil, detail: String? = nil, id: String? = nil) -> SettingsRow {
        SettingsRow(id: id ?? "settings.page.\(page.identifier)", title: page.title, detail: detail ?? page.summary,
                    kind: .navigation(value: value, route: .page(page)))
    }

    static func action(_ id: String, _ title: String, detail: String? = nil, role: ButtonRole? = nil, isEnabled: Bool = true,
                       confirmation: Confirmation? = nil, perform: @escaping () -> Void) -> SettingsRow {
        SettingsRow(id: id, title: title, detail: detail,
                    kind: .action(Action(role: role, isEnabled: isEnabled, confirmation: confirmation, perform: perform)))
    }

    static func info(_ id: String, _ title: String, _ value: String, detail: String? = nil) -> SettingsRow {
        SettingsRow(id: id, title: title, detail: detail, kind: .info(value))
    }
}

extension SettingsPage {
    /// The page's name in accessibility identifiers: `settings.page.look`.
    var identifier: String {
        switch self {
        case .root: "root"
        case .account: "account"
        case .look: "look"
        case .topBar: "topBar"
        case .themeMusic: "themeMusic"
        case .detailsPage: "detailsPage"
        case .requests: "requests"
        case .addons: "addons"
        case .about: "about"
        case .addon(let id): "addon.\(id)"
        }
    }
}
