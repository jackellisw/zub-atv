import SwiftUI

/// The app's colours, passed through the environment. One default for now;
/// theming (build step 3) adds more.
struct Theme: Sendable {
    var background = Color(red: 0.05, green: 0.055, blue: 0.065)
    var surface = Color.white.opacity(0.08)
    var text = Color.white
    var secondaryText = Color.white.opacity(0.6)
    var accent = Color(red: 0.45, green: 0.74, blue: 0.96)
    var warning = Color(red: 1, green: 0.72, blue: 0.42)

    static let standard = Theme()
}

extension EnvironmentValues {
    @Entry var theme = Theme.standard
}

/// A small capsule button: the details page and setup screens use it instead of
/// tvOS's full-width buttons. Focus fills it and lifts it slightly.
struct CompactButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.theme) private var theme

        var body: some View {
            configuration.label
                .font(.system(size: 27, weight: .semibold))
                .labelStyle(CompactLabelStyle())
                .lineLimit(1)
                .padding(.horizontal, 30)
                .padding(.vertical, 16)
                .foregroundStyle(isFocused ? Color.black : theme.text)
                .background(Capsule().fill(isFocused ? Color.white : theme.surface.opacity(1.6)))
                .scaleEffect(isFocused ? (configuration.isPressed ? 1.02 : 1.08) : 1)
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 18, y: 10)
                .animation(.easeOut(duration: 0.16), value: isFocused)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
