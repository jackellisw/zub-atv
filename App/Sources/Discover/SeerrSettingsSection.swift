import SwiftUI

/// Settings → Requests (Seerr): the address, sign-in through the Jellyfin account, status, sign out.
struct SeerrSettingsSection: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var seerr = session.seerr
        VStack(alignment: .leading, spacing: 24) {
            SettingsHeading("Requests (Seerr)", detail: "Discover, requests, and search beyond your library.")
            switch seerr.state {
            case .signedIn(let client, let name):
                Text("Signed in as \(name ?? session.account.userName)  ·  \(client.session.baseURL.absoluteString)")
                    .font(.system(size: 29))
                    .accessibilityIdentifier("seerr.status")
                HStack(spacing: 24) {
                    Button("Sign Out of Seerr") { seerr.signOut() }
                        .accessibilityIdentifier("seerr.signOut")
                    RegionMenu()
                }
                .buttonStyle(CompactButtonStyle())
            case .signedOut(let step):
                signedOut(step, seerr: seerr)
            }
            if let failure = seerr.failure {
                Text(failure)
                    .foregroundStyle(theme.warning)
                    .accessibilityIdentifier("seerr.error")
            }
        }
    }

    @ViewBuilder
    private func signedOut(_ step: SeerrAccount.Step, seerr: SeerrAccount) -> some View {
        @Bindable var seerr = seerr
        switch step {
        case .idle:
            HStack(spacing: 24) {
                addressField(seerr)
                Button("Sign In") { seerr.signInWithQuickConnect() }
                    .accessibilityIdentifier("seerr.signIn")
                Button("Use Password") { seerr.usePassword() }
            }
            .buttonStyle(CompactButtonStyle())
        case .quickConnect(let code):
            HStack(spacing: 16) {
                ProgressView()
                Text("Signing in with your Jellyfin account\(code.map { " (code \($0))" } ?? "")…")
                    .foregroundStyle(theme.secondaryText)
                Button("Cancel") { seerr.cancel() }
                Button("Use Password") { seerr.usePassword() }
            }
            .buttonStyle(CompactButtonStyle())
            .accessibilityIdentifier("seerr.connecting")
        case .password, .working:
            VStack(alignment: .leading, spacing: 20) {
                addressField(seerr)
                TextField("Jellyfin username", text: $seerr.username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(width: 760)
                SecureField("Jellyfin password", text: $seerr.password)
                    .textContentType(.password)
                    .onSubmit { seerr.signInWithPassword() }
                    .frame(width: 760)
                    .accessibilityIdentifier("seerr.password")
                HStack(spacing: 24) {
                    Button("Sign In") { seerr.signInWithPassword() }
                        .disabled(step == .working || seerr.username.isEmpty)
                        .accessibilityIdentifier("seerr.signInPassword")
                    Button("Use Quick Connect") { seerr.signInWithQuickConnect() }
                    if step == .working { ProgressView() }
                }
                .buttonStyle(CompactButtonStyle())
            }
        }
    }

    private func addressField(_ seerr: SeerrAccount) -> some View {
        @Bindable var seerr = seerr
        return TextField("Seerr address, like 192.168.1.20:5055", text: $seerr.address)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .frame(width: 760)
            .accessibilityIdentifier("seerr.address")
    }
}

/// The country whose streaming catalogues the library pages' "Popular on …" rows read.
private struct RegionMenu: View {
    static let regions = ["GB", "IE", "US", "CA", "AU", "NZ", "DE", "FR", "ES", "IT", "NL", "SE", "NO", "DK"]
    @Environment(Session.self) private var session

    var body: some View {
        let discover = session.discover
        Menu {
            ForEach(Self.regions, id: \.self) { code in
                Button(Self.name(code)) { discover.region = code }
            }
        } label: {
            Text(label)
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier("seerr.region")
    }

    private var label: String {
        "Streaming in \(Self.name(session.discover.region))"
    }

    private static func name(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }
}

/// A Settings section title with one line under it, labelled like the Look section.
struct SettingsHeading: View {
    let title: String
    let detail: String
    @Environment(\.theme) private var theme

    init(_ title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 29)).foregroundStyle(theme.secondaryText)
            Text(detail).font(.system(size: 22)).foregroundStyle(theme.secondaryText.opacity(0.8))
        }
    }
}
