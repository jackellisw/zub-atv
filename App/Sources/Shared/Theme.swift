import SwiftUI
import UIKit
import ZenLook

/// The current look resolved into what views draw with: colours, corner radius, spacing, row
/// titles and the focus effect. Passed through the environment; structural choices (navigation,
/// hero, card shapes) are read from the preset itself.
struct Theme: Sendable {
    var background = Palette.graphite.background.color
    /// Where the background ends when it fades corner to corner; nil when it is one colour.
    var backgroundEnd: Color?
    var surface = Palette.graphite.surface.color
    var text = Color.white
    var secondaryText = Palette.graphite.secondaryText.color
    var accent = Accent.glacier.color
    /// Text drawn on the accent: black on the light accents, white on the rest.
    var onAccent = Color.black
    var warning = Color(red: 1, green: 0.72, blue: 0.42)
    var cornerRadius = Corners.rounded.radius
    /// Between cards in a row, and between rows on a page.
    var cardSpacing = Spacing.standard.cards
    var rowSpacing = Spacing.standard.rows
    var rowTitleFont = RowTitleStyle.quiet.font
    var rowTitleColor = Palette.graphite.secondaryText.color
    var focus = FocusEffect.lift

    static let standard = Theme()

    init() {}

    init(_ look: Preset) {
        let palette = look.palette
        background = palette.background.color
        backgroundEnd = palette.backgroundEnd?.color
        surface = palette.surface.color
        text = palette.text.color
        secondaryText = palette.secondaryText.color
        accent = look.accent.color
        onAccent = look.accent.isLight ? .black : .white
        cornerRadius = look.corners.radius
        cardSpacing = look.spacing.cards
        rowSpacing = look.spacing.rows
        rowTitleFont = look.rowTitles.font
        rowTitleColor = look.rowTitles == .quiet ? secondaryText : text
        focus = look.focus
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

/// One colour as sRGB components, so SwiftUI views and the UIKit grid draw the same value.
struct RGB: Sendable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }

    static func white(_ alpha: Double) -> RGB { RGB(red: 1, green: 1, blue: 1, alpha: alpha) }
}

extension Palette {
    var background: RGB {
        switch self {
        // #0A0D12: near-black, a little towards blue.
        case .graphite: RGB(red: 0.039, green: 0.051, blue: 0.071)
        case .black: RGB(red: 0, green: 0, blue: 0)
        case .midnight: RGB(red: 0.035, green: 0.05, blue: 0.17)
        case .navy: RGB(red: 0.03, green: 0.08, blue: 0.18)
        }
    }

    /// The bottom-right colour of a background that fades from `background` across the screen.
    var backgroundEnd: RGB? {
        self == .midnight ? RGB(red: 0.16, green: 0.06, blue: 0.30) : nil
    }

    /// Cards whose artwork has not loaded, and the All Titles card.
    var surface: RGB {
        switch self {
        case .graphite: RGB(red: 0.82, green: 0.9, blue: 1, alpha: 0.09)
        case .black: .white(0.1)
        case .midnight: RGB(red: 0.75, green: 0.75, blue: 1, alpha: 0.12)
        case .navy: RGB(red: 0.6, green: 0.75, blue: 1, alpha: 0.12)
        }
    }

    var text: RGB { .white(1) }

    var secondaryText: RGB {
        switch self {
        case .graphite: RGB(red: 0.84, green: 0.89, blue: 0.95, alpha: 0.66)
        case .black: .white(0.68)
        case .midnight: RGB(red: 0.82, green: 0.8, blue: 0.97, alpha: 0.72)
        case .navy: RGB(red: 0.78, green: 0.86, blue: 1, alpha: 0.7)
        }
    }
}

extension Accent {
    /// sRGB components. Glacier is the icon's (#7DC7E3).
    private var rgb: (Double, Double, Double) {
        switch self {
        case .glacier: (0.490, 0.780, 0.890)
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
    var isLight: Bool { self == .white || self == .amber || self == .glacier }
}

extension Corners {
    /// Points, at a card's size. Larger panels add a little.
    var radius: CGFloat {
        switch self {
        case .square: 4
        case .rounded: 12
        case .round: 20
        }
    }
}

extension Spacing {
    /// Between cards in a row. Standard, which every built-in look uses, leaves the lift of a
    /// focused landscape card just clear of its neighbours.
    var cards: CGFloat {
        switch self {
        case .tight: 24
        case .standard: 30
        case .roomy: 40
        }
    }

    /// Between one row's cards and the next row's title, on top of the room focus takes.
    var rows: CGFloat {
        switch self {
        case .tight: 12
        case .standard: 20
        case .roomy: 36
        }
    }

    /// How the library grid scales its gaps between columns.
    var gridScale: CGFloat {
        switch self {
        case .tight: 0.8
        case .standard: 1
        case .roomy: 1.2
        }
    }
}

extension RowTitleStyle {
    var font: Font {
        switch self {
        case .quiet: .system(size: 32, weight: .semibold)
        case .bold: .system(size: 32, weight: .bold)
        case .large: .system(size: 38, weight: .semibold)
        }
    }
}

/// What a control is drawn on: Liquid Glass, tinted or not, an opaque colour, or nothing.
/// Glass is for controls floating over content, never for the content itself.
enum ControlFill {
    case glass(tint: Color? = nil)
    case solid(Color)
    case none
}

extension Theme {
    /// Every focused control in the look's chrome: the accent, so each preset keeps its colour.
    var focusFill: ControlFill { .glass(tint: accent) }
}

extension View {
    /// The glass sits behind the label, outside any `GlassEffectContainer`: a label inside the
    /// glass, or glass a container draws, keeps the offset of a focus lift's `scaleEffect` but not
    /// its scale (tvOS 27.2), so focused text slid off centre or went under the glass.
    func controlFill(_ fill: ControlFill, in shape: some Shape) -> some View {
        background {
            switch fill {
            case .glass(let tint): Color.clear.glassEffect(.regular.tint(tint), in: shape)
            case .solid(let color): shape.fill(color)
            case .none: EmptyView()
            }
        }
    }
}

/// A small capsule button: the details page and setup screens use it instead of
/// tvOS's full-width buttons. At rest it is glass; focus fills it with the accent and lifts it
/// slightly. A prominent one is filled in the text colour before it has focus, as Apple's Play is.
struct CompactButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, prominent: prominent)
    }

    private struct Styled: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.theme) private var theme

        var body: some View {
            configuration.label
                .font(.system(size: 27, weight: .semibold))
                .labelStyle(CompactLabelStyle())
                .lineLimit(1)
                .padding(.horizontal, 30)
                .padding(.vertical, 16)
                .foregroundStyle(isFocused ? theme.onAccent : prominent ? .black : theme.text)
                .controlFill(isFocused ? theme.focusFill : prominent ? .solid(theme.text) : .glass(), in: .capsule)
                .scaleEffect(isFocused ? (configuration.isPressed ? 1.02 : 1.08) : 1)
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
