import AddonKit
import SwiftUI

/// Settings → Addons: the installed Stremio addons in stream order, install from a link
/// (typed on the TV or sent from the iPhone's keyboard), reorder, remove.
struct AddonSettingsSection: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var removing: InstalledAddon?

    var body: some View {
        @Bindable var addons = session.addons
        VStack(alignment: .leading, spacing: 24) {
            SettingsHeading(
                "Addons",
                detail: "Streams for titles your server doesn't have. Play starts the first stream of the first addon that has one."
            )
            ForEach(Array(addons.installed.enumerated()), id: \.element.id) { index, addon in
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(addon.name).font(.system(size: 29, weight: .semibold))
                        Text(["Version \(addon.manifest.version)", kinds(addon.manifest)].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                            .font(.system(size: 23))
                            .foregroundStyle(theme.secondaryText)
                    }
                    .frame(width: 760, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("addon.row")
                    Button("Move Up") { addons.move(addon.id, by: -1) }
                        .disabled(index == 0)
                    Button("Move Down") { addons.move(addon.id, by: 1) }
                        .disabled(index == addons.installed.count - 1)
                    Button("Remove") { removing = addon }
                }
                .buttonStyle(CompactButtonStyle())
                .focusSection()
            }
            HStack(spacing: 24) {
                TextField("Addon link, ending in manifest.json", text: $addons.link)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { addons.install() }
                    .frame(width: 760)
                    .accessibilityIdentifier("addons.link")
                Button("Install") { addons.install() }
                    .buttonStyle(CompactButtonStyle())
                    .disabled(addons.installing || addons.link.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("addons.install")
                if addons.installing { ProgressView() }
            }
            if let failure = addons.failure {
                Text(failure)
                    .foregroundStyle(theme.warning)
                    .accessibilityIdentifier("addons.error")
            }
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "this addon")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } },
            presenting: removing
        ) { addon in
            Button("Remove", role: .destructive) { addons.remove(addon.id) }
        } message: { _ in
            Text("To add it back you'll need its link again, including any key in it.")
        }
    }

    /// "Movies, Shows": what the addon has streams for.
    private func kinds(_ manifest: AddonManifest) -> String {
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
