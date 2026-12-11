import SwiftUI

/// A Settings page: its sections under small uppercase headings, one full-width pill per row,
/// and beside them a pane describing the focused row.
struct SettingsList: View {
    let page: SettingsPage
    let sections: [SettingsSection]
    @FocusState private var focused: String?
    @State private var asking: Asking?
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 80) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 44) {
                    Text(page.title)
                        .font(.system(size: 52, weight: .bold))
                        .accessibilityIdentifier("settings.title")
                    ForEach(sections) { section in
                        sectionView(section)
                    }
                }
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollClipDisabled()
            .frame(width: 1040)
            SettingsPane(page: page, row: focusedRow)
                .padding(.top, 140)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Down from anywhere along the tab bar reaches the rows.
        .focusSection()
        .confirmationDialog(asking?.confirmation.title ?? "", isPresented: isAsking, titleVisibility: .visible, presenting: asking) { asking in
            Button(asking.confirmation.button, role: asking.role, action: asking.perform)
        } message: { asking in
            if let message = asking.confirmation.message { Text(message) }
        }
    }

    private func sectionView(_ section: SettingsSection) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title = section.title {
                Text(title.uppercased())
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .padding(.leading, 36)
            }
            ForEach(section.rows) { row in
                SettingsRowView(row: row, page: page) { asking = $0 }
                    .focused($focused, equals: row.id)
            }
            if let footer = section.footer {
                Text(footer.text)
                    .font(.system(size: 24))
                    .foregroundStyle(footer.isWarning ? theme.warning : theme.secondaryText)
                    .padding(.horizontal, 36)
                    .accessibilityIdentifier(footer.id)
            }
        }
        .focusSection()
    }

    private var focusedRow: SettingsRow? {
        sections.lazy.flatMap(\.rows).first { $0.id == focused }
    }

    private var isAsking: Binding<Bool> {
        Binding { asking != nil } set: { if !$0 { asking = nil } }
    }

    /// An action waiting for the person to confirm it.
    struct Asking {
        let confirmation: SettingsRow.Confirmation
        let role: ButtonRole?
        let perform: () -> Void
    }
}

/// One row, drawn and acting by its kind.
private struct SettingsRowView: View {
    let row: SettingsRow
    let page: SettingsPage
    let ask: (SettingsList.Asking) -> Void

    @ViewBuilder
    var body: some View {
        switch row.kind {
        case .toggle(let isOn):
            Button { isOn.wrappedValue.toggle() } label: {
                RowLabel(title: row.title, value: isOn.wrappedValue ? "On" : "Off")
            }
            .buttonStyle(SettingsRowStyle())
            .accessibilityIdentifier(row.id)
            .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
        case .picker(let picker):
            NavigationLink(value: SettingsRoute.options(page, row: row.id)) {
                RowLabel(title: row.title, value: picker.value, chevron: true)
            }
            .buttonStyle(SettingsRowStyle())
            .accessibilityIdentifier(row.id)
            .accessibilityValue(picker.value)
        case .navigation(let value, let route):
            NavigationLink(value: route) {
                RowLabel(title: row.title, value: value, chevron: true)
            }
            .buttonStyle(SettingsRowStyle())
            .accessibilityIdentifier(row.id)
            .accessibilityValue(value ?? "")
        case .action(let action):
            Button(role: action.role) {
                if let confirmation = action.confirmation {
                    ask(.init(confirmation: confirmation, role: action.role, perform: action.perform))
                } else {
                    action.perform()
                }
            } label: {
                RowLabel(title: row.title, value: nil, isDestructive: action.role == .destructive)
            }
            .buttonStyle(SettingsRowStyle())
            .disabled(!action.isEnabled)
            .accessibilityIdentifier(row.id)
        case .text(let entry):
            TextRow(id: row.id, title: row.title, entry: entry)
        case .info(let value):
            Button {} label: {
                RowLabel(title: row.title, value: value)
            }
            .buttonStyle(SettingsRowStyle())
            .accessibilityIdentifier(row.id)
            .accessibilityValue(value)
        }
    }
}

/// The title on the left, the value on the right in secondary text, then a chevron for a row
/// that opens a page.
private struct RowLabel: View {
    let title: String
    let value: String?
    var chevron = false
    var isDestructive = false
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        HStack(spacing: 18) {
            Text(title)
                .foregroundStyle(isDestructive && !isFocused ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
                .layoutPriority(1)
            Spacer(minLength: 24)
            if let value {
                Text(value).foregroundStyle(.secondary)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// A row that takes text: Select opens the tvOS keyboard. The field fills the row, its title
/// on the left, so it reads like the rows around it.
private struct TextRow: View {
    let id: String
    let title: String
    let entry: SettingsRow.TextEntry
    @FocusState private var isFocused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 18) {
            Text(title)
                .layoutPriority(1)
            Spacer(minLength: 24)
            field
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
                .focused($isFocused)
                .onSubmit { entry.submit?() }
                .accessibilityIdentifier(id)
        }
        .font(.system(size: 29, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .foregroundStyle(isFocused ? Color.black : theme.text)
        .settingsPill(focused: isFocused)
    }

    @ViewBuilder
    private var field: some View {
        if entry.isSecure {
            SecureField(entry.prompt, text: entry.text)
                .textContentType(entry.contentType)
        } else {
            TextField(entry.prompt, text: entry.text)
                .textContentType(entry.contentType)
                .keyboardType(entry.keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

/// The pane beside a page's rows: what the focused row does, or what the page it opens holds.
private struct SettingsPane: View {
    let page: SettingsPage
    let row: SettingsRow?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Image(systemName: shown.symbol)
                .font(.system(size: 96, weight: .light))
                .foregroundStyle(theme.accent)
                .frame(width: 180, height: 180)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
            Text(title)
                .font(.system(size: 38, weight: .bold))
            Text(detail)
                .font(.system(size: 27))
                .foregroundStyle(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.15), value: row?.id)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.pane")
    }

    /// The page the focused row opens, else this page.
    private var shown: SettingsPage {
        if case .navigation(_, .page(let target)) = row?.kind { target } else { page }
    }

    private var title: String { row?.title ?? page.title }
    private var detail: String { row?.detail ?? page.summary }
}

/// A picker row's options, the chosen one ticked; Select chooses one and goes back.
struct SettingsOptions: View {
    let title: String
    let picker: SettingsRow.Picker
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 52, weight: .bold))
                    .padding(.bottom, 30)
                ForEach(picker.options) { option in
                    Button {
                        picker.choose(option.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 18) {
                            Text(option.title)
                            Spacer()
                            if option.isSelected { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }
                    }
                    .buttonStyle(SettingsRowStyle())
                    .accessibilityIdentifier(option.id)
                    .accessibilityAddTraits(option.isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 40)
            .frame(width: 1040, alignment: .leading)
        }
        .scrollClipDisabled()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .focusSection()
    }
}

/// A full-width glass pill; focused, it fills white with dark text.
struct SettingsRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.theme) private var theme

        var body: some View {
            configuration.label
                .font(.system(size: 29, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 36)
                .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                .foregroundStyle(isFocused ? Color.black : theme.text)
                .opacity(isEnabled ? 1 : 0.45)
                .settingsPill(focused: isFocused, pressed: configuration.isPressed)
        }
    }
}

private extension View {
    func settingsPill(focused: Bool, pressed: Bool = false) -> some View {
        controlFill(focused ? .solid(.white) : .glass(), in: Capsule())
            .scaleEffect(pressed ? 0.98 : focused ? 1.03 : 1)
            .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 18, y: 10)
            .animation(.easeOut(duration: 0.14), value: focused)
    }
}
