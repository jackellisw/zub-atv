import SwiftUI

/// Settings → Requests (Seerr): the address, sign-in through the Jellyfin account, status,
/// the streaming region, sign out.
@MainActor
enum SeerrSettings {
    static let regions = ["GB", "IE", "US", "CA", "AU", "NZ", "DE", "FR", "ES", "IT", "NL", "SE", "NO", "DK"]

    static func sections(_ seerr: SeerrAccount, discover: DiscoverModel, userName: String) -> [SettingsSection] {
        let failure = seerr.failure.map { SettingsSection.Footer(text: $0, id: "seerr.error") }
        switch seerr.state {
        case .signedIn(let client, let name):
            let region = SettingsRow.Picker(
                value: regionName(discover.region),
                options: regions.map { .init(id: "seerr.region.\($0)", title: regionName($0), isSelected: $0 == discover.region) },
                choose: { id in discover.region = String(id.dropFirst("seerr.region.".count)) }
            )
            return [
                SettingsSection(title: "Seerr", rows: [
                    .info("seerr.status", "Signed In As", name ?? userName, detail: client.session.baseURL.absoluteString),
                    SettingsRow(id: "seerr.region", title: "Streaming Region",
                                detail: "The country whose streaming catalogues the library pages' \"Popular on…\" rows read.", kind: .picker(region)),
                ], footer: failure),
                SettingsSection(rows: [
                    .action("seerr.signOut", "Sign Out of Seerr", role: .destructive) { seerr.signOut() },
                ]),
            ]
        case .signedOut(let step):
            return [SettingsSection(title: "Seerr", rows: signedOut(step, seerr: seerr), footer: failure)]
        }
    }

    private static func signedOut(_ step: SeerrAccount.Step, seerr: SeerrAccount) -> [SettingsRow] {
        let address = SettingsRow(
            id: "seerr.address", title: "Address", detail: "Seerr's address and port, like 192.168.1.20:5055.",
            kind: .text(.init(text: Binding { seerr.address } set: { seerr.address = $0 }, prompt: "192.168.1.20:5055",
                              contentType: .URL, keyboard: .URL))
        )
        let quickConnect = SettingsRow.action(
            "seerr.signIn", "Sign In with Quick Connect", detail: "Signs in with your Jellyfin account; this Apple TV approves it."
        ) { seerr.signInWithQuickConnect() }
        let usePassword = SettingsRow.action("seerr.usePassword", "Use Password", detail: "Sign in with your Jellyfin username and password.") {
            seerr.usePassword()
        }
        switch step {
        case .idle:
            return [address, quickConnect, usePassword]
        case .quickConnect(let code):
            return [
                .info("seerr.connecting", "Signing In…", code.map { "Code \($0)" } ?? "", detail: "Signing in with your Jellyfin account."),
                .action("seerr.cancel", "Cancel") { seerr.cancel() },
                usePassword,
            ]
        case .password, .working:
            return [
                address,
                SettingsRow(id: "seerr.username", title: "Username", kind: .text(.init(
                    text: Binding { seerr.username } set: { seerr.username = $0 }, prompt: "Jellyfin username", contentType: .username
                ))),
                SettingsRow(id: "seerr.password", title: "Password", kind: .text(.init(
                    text: Binding { seerr.password } set: { seerr.password = $0 }, prompt: "Jellyfin password", isSecure: true,
                    contentType: .password, submit: { seerr.signInWithPassword() }
                ))),
                .action("seerr.signInPassword", step == .working ? "Signing In…" : "Sign In",
                        isEnabled: step != .working && !seerr.username.isEmpty) { seerr.signInWithPassword() },
                .action("seerr.useQuickConnect", "Use Quick Connect") { seerr.signInWithQuickConnect() },
            ]
        }
    }

    private static func regionName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }
}
