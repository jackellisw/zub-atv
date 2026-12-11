import SwiftUI
import ZenCache

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var confirmingSignOut = false
    @AppStorage(ThemeMusic.enabledKey) private var themeMusic = true
    @AppStorage(ThemeMusic.volumeKey) private var themeVolume = ThemeVolume.medium

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 48) {
                Grid(alignment: .leading, horizontalSpacing: 60, verticalSpacing: 28) {
                    row("Server", "\(session.account.serverName)  ·  \(session.account.baseURL.absoluteString)")
                    row("User", session.account.userName)
                    row("Library", syncDescription)
                }
                HStack(spacing: 24) {
                    Button("Sync Now") { session.refresh() }
                        .disabled(isSyncing)
                    Button {
                        themeMusic.toggle()
                        if !themeMusic { session.themes.silence() }
                    } label: {
                        Label(themeMusic ? "Theme Music On" : "Theme Music Off", systemImage: themeMusic ? "music.note" : "speaker.slash")
                    }
                    .accessibilityIdentifier("settings.themeMusic")
                    Button {
                        themeVolume = themeVolume.next
                        session.themes.volumeChanged()
                    } label: {
                        Label("Theme Volume: \(themeVolume.rawValue.capitalized)", systemImage: themeVolume.symbol)
                    }
                    .disabled(!themeMusic)
                    .accessibilityIdentifier("settings.themeVolume")
                    Button("Sign Out") { confirmingSignOut = true }
                        .accessibilityIdentifier("settings.signOut")
                }
                .buttonStyle(CompactButtonStyle())
                LookSection()
                DetailsSettingsSection()
                SeerrSettingsSection()
                AddonSettingsSection()
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .backReachesSideMenu()
        .confirmationDialog("Sign out of \(session.account.serverName)?", isPresented: $confirmingSignOut) {
            Button("Sign Out", role: .destructive) { Task { await app.signOut() } }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(theme.secondaryText)
            Text(value)
        }
        .font(.system(size: 29))
    }

    private var isSyncing: Bool {
        if case .syncing = session.syncState { true } else { false }
    }

    private var syncDescription: String {
        switch session.syncState {
        case .syncing(let progress):
            let place = progress.library.map { " \($0)" } ?? ""
            return "Syncing\(place)… \(progress.itemsSynced) items so far"
        case .failed(let error):
            return "Last sync failed. \(Format.error(error))"
        case .idle:
            guard let date = session.lastSynced else { return "Not synced yet" }
            return "Synced \(date.formatted(.relative(presentation: .named)))"
        }
    }
}
