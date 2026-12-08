import JellyfinKit
import SwiftUI
import ZenCore

struct SetupView: View {
    @Bindable var model: SetupModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            Text("Zen Media")
                .font(.headline)
                .foregroundStyle(theme.secondaryText)
            if let notice = model.notice, model.screen == .findServer {
                Text(notice).foregroundStyle(theme.warning)
            }
            switch model.screen {
            case .findServer: findServer
            case .quickConnect(let server, let code): quickConnect(server, code: code)
            case .password(let server): passwordForm(server)
            }
            status
        }
        .frame(width: 1200, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand(perform: model.screen == .findServer ? nil : { model.back() })
    }

    // MARK: Find a server

    private var findServer: some View {
        VStack(alignment: .leading, spacing: 36) {
            heading("Connect to Your Server", "Pick your Jellyfin or Emby server, or type its address.")
            VStack(alignment: .leading, spacing: 20) {
                ForEach(model.servers, id: \.id) { server in
                    Button { model.connect(to: server.url.absoluteString) } label: {
                        Label("\(server.name)  \(Text("\(server.kind.name)  \(server.url.absoluteString)").foregroundStyle(.secondary))", systemImage: "server.rack")
                    }
                    .accessibilityIdentifier("setup.server")
                }
                discoveryStatus
            }
            .buttonStyle(CompactButtonStyle())
            HStack(spacing: 24) {
                TextField("Server address, like 192.168.1.20:8096", text: $model.address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { model.connect(to: model.address) }
                    .frame(width: 760)
                    .accessibilityIdentifier("setup.address")
                Button("Connect") { model.connect(to: model.address) }
                    .buttonStyle(CompactButtonStyle())
                    .disabled(model.address.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("setup.connect")
            }
        }
        .task { await model.discover() }
    }

    @ViewBuilder
    private var discoveryStatus: some View {
        switch model.discovery {
        case .searching:
            HStack(spacing: 16) {
                ProgressView()
                Text("Looking for servers on your network…")
            }
            .foregroundStyle(theme.secondaryText)
        case .finished where model.servers.isEmpty:
            Text("No servers answered on this network.").foregroundStyle(theme.secondaryText)
        case .unavailable where model.servers.isEmpty:
            Text("This network can't be searched.").foregroundStyle(theme.secondaryText)
        case .finished, .unavailable:
            EmptyView()
        }
    }

    // MARK: Sign in

    private func quickConnect(_ server: ServerInfo, code: String?) -> some View {
        VStack(alignment: .leading, spacing: 36) {
            heading(
                "Sign in to \(server.name)",
                "On your phone or computer, open Jellyfin, choose Quick Connect in your profile, and enter this code."
            )
            if let code {
                Text(spaced(code))
                    .font(.system(size: 150, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .accessibilityLabel(code)
                    .accessibilityIdentifier("quickConnect.code")
                HStack(spacing: 16) {
                    ProgressView()
                    Text("Waiting for approval…")
                }
                .foregroundStyle(theme.secondaryText)
            } else {
                ProgressView("Getting a code…")
            }
            HStack(spacing: 24) {
                Button("Use Password Instead") { model.usePassword() }
                    .accessibilityIdentifier("setup.usePassword")
                Button("Choose Another Server") { model.back() }
            }
            .buttonStyle(CompactButtonStyle())
        }
    }

    private func passwordForm(_ server: ServerInfo) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            heading("Sign in to \(server.name)", server.url.absoluteString)
            TextField("Username", text: $model.username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(width: 760)
                .accessibilityIdentifier("signIn.username")
            SecureField("Password", text: $model.password)
                .textContentType(.password)
                .onSubmit { model.submitPassword() }
                .frame(width: 760)
                .accessibilityIdentifier("signIn.password")
            HStack(spacing: 24) {
                Button("Sign In") { model.submitPassword() }
                    .disabled(model.username.isEmpty)
                    .accessibilityIdentifier("signIn.submit")
                if server.kind == .jellyfin {
                    Button("Use Quick Connect") { model.useQuickConnect() }
                }
                Button("Choose Another Server") { model.back() }
            }
            .buttonStyle(CompactButtonStyle())
        }
    }

    // MARK: Parts

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            Text(detail).foregroundStyle(theme.secondaryText)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch model.status {
        case .idle: EmptyView()
        case .working:
            HStack(spacing: 16) {
                ProgressView()
                Text("Connecting…")
            }
            .foregroundStyle(theme.secondaryText)
        case .failed(let message):
            Text(message)
                .foregroundStyle(theme.warning)
                .accessibilityIdentifier("setup.error")
        }
    }

    /// "123456" reads more easily as "123 456".
    private func spaced(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }
}
