import SwiftUI
import ZenLook

/// Settings → Top Bar: a switch per library for its section in the top bar.
struct TopBarSection: View {
    @Environment(Session.self) private var session
    @Environment(TopBarLibraries.self) private var topBar

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsHeading("Top Bar", detail: "The libraries with a section in the top bar. Hidden ones stay on Home and in Search.")
            HStack(spacing: 24) {
                ForEach(session.libraries) { library in
                    let shown = topBar.isShown(library)
                    Button { topBar.setShown(!shown, for: library) } label: {
                        Label(library.name, systemImage: shown ? "checkmark.circle.fill" : "circle")
                    }
                    .accessibilityIdentifier("settings.topBar.\(library.name)")
                    .accessibilityValue(shown ? "Shown" : "Hidden")
                }
            }
            .buttonStyle(CompactButtonStyle())
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
        }
    }
}
