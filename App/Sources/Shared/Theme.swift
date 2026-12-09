import SwiftUI
import UIKit
import ZenLook

/// The app's colours, passed through the environment. The active preset picks the accent.
struct Theme: Sendable {
    var background = Color(red: 0.05, green: 0.055, blue: 0.065)
    var surface = Color.white.opacity(0.08)
    var text = Color.white
    var secondaryText = Color.white.opacity(0.6)
    var accent = Accent.magenta.color
    /// Text drawn on the accent: black on the light accents, white on the rest.
    var onAccent = Color.white
    var warning = Color(red: 1, green: 0.72, blue: 0.42)

    static let standard = Theme()

    init() {}

    init(_ look: Preset) {
        accent = look.accent.color
        onAccent = look.accent.isLight ? .black : .white
    }
}

extension EnvironmentValues {
    @Entry var theme = Theme.standard
    /// The active preset, unsaved changes included.
    @Entry var look = Preset.zen
}

extension View {
    /// Puts the current look, and the theme it implies, into the environment.
    func look(_ look: Preset) -> some View {
        environment(\.look, look).environment(\.theme, Theme(look))
    }
}

extension Accent {
    /// sRGB components. Magenta is the icon's (#c026d3).
    private var rgb: (Double, Double, Double) {
        switch self {
        case .magenta: (0.753, 0.149, 0.827)
        case .blue: (0.231, 0.510, 0.965)
        case .cobalt: (0.153, 0.275, 1)
        case .teal: (0.078, 0.722, 0.651)
        case .green: (0.133, 0.773, 0.369)
        case .amber: (0.961, 0.620, 0.043)
        case .orange: (0.976, 0.451, 0.086)
        case .red: (0.937, 0.267, 0.267)
        case .crimson: (0.898, 0.035, 0.078)
        case .white: (1, 1, 1)
        }
    }

    var color: Color { Color(red: rgb.0, green: rgb.1, blue: rgb.2) }
    var uiColor: UIColor { UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1) }
    var isLight: Bool { self == .white || self == .amber }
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
                .foregroundStyle(isFocused ? theme.onAccent : theme.text)
                .background(Capsule().fill(isFocused ? theme.accent : theme.surface.opacity(1.6)))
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
