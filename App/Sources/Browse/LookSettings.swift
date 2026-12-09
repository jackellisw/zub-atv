import SwiftUI
import ZenCore
import ZenLook

/// Settings' Look section: apply a preset in one press, or open the editor.
struct LookSection: View {
    @Environment(PresetStore.self) private var presets
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Look")
                .font(.system(size: 29))
                .foregroundStyle(theme.secondaryText)
            // Customize leads, so it stays at the left edge however many presets follow, with
            // the sections below it a press away.
            HStack(spacing: 18) {
                Button { editing = true } label: {
                    Label("Customize", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(CompactButtonStyle())
                .accessibilityIdentifier("look.customize")
                PresetChips()
            }
            .focusSection()
        }
        .fullScreenCover(isPresented: $editing) {
            LookEditor()
                .environment(presets)
                .environment(session)
        }
    }
}

/// Every preset as a chip; pressing one applies it.
private struct PresetChips: View {
    @Environment(PresetStore.self) private var presets

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(presets.presets) { preset in
                    Button(preset.name) { presets.apply(preset.id) }
                        .buttonStyle(ChipStyle(isSelected: preset.id == presets.activeID))
                        .accessibilityIdentifier("look.preset.\(preset.name)")
                }
            }
            .padding(.vertical, 16)
        }
        .scrollClipDisabled()
    }
}

/// Edits the current look with a live preview of the screen the focused option changes.
/// Changes apply at once and are kept as unsaved edits of the active preset until saved.
struct LookEditor: View {
    @Environment(PresetStore.self) private var presets
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @FocusState private var focus: Control?
    @State private var preview = PreviewSubject.home
    @State private var naming: Naming?
    @State private var name = ""
    @State private var confirmingDelete = false
    @FocusState private var nameFocused: Bool

    fileprivate enum Control: Hashable {
        /// An option that changes cards on Home and in the grids.
        case cards
        case details, grid(Library)
    }

    private enum Naming { case new, rename }

    var body: some View {
        let look = presets.look
        HStack(alignment: .top, spacing: 60) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 44) {
                    header
                    presetSection
                    colourSection(look)
                    cardsSection(look)
                    homeSection(look)
                    librariesSection(look)
                    section("Details Page") {
                        OptionRow(title: "Layout", value: look.details.title, id: "look.option.details") {
                            presets.edit { $0.details = $0.details.next }
                        }
                        .focused($focus, equals: .details)
                    }
                    layoutSection(look)
                }
                .padding(.vertical, 40)
                .frame(width: 880, alignment: .leading)
            }
            .scrollClipDisabled()
            .frame(width: 880)
            VStack(alignment: .leading, spacing: 18) {
                Text(preview.caption)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                LookPreview(subject: preview)
            }
            .padding(.top, 140)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { LookBackground() }
        .look(look)
        .onChange(of: focus) { _, control in
            preview = PreviewSubject(control, current: preview, sample: detailsSample)
        }
        .confirmationDialog("Delete \(presets.active.name)?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { presets.delete(presets.activeID) }
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Look").font(.system(size: 52, weight: .bold))
            Text(presets.edits == nil ? presets.active.name : "\(presets.active.name) · Edited")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(theme.secondaryText)
                .accessibilityIdentifier("look.current")
        }
    }

    private var presetSection: some View {
        section("Presets") {
            PresetChips().focusSection()
            if naming != nil { nameField } else { presetActions }
        }
    }

    /// Takes a name in place of the preset buttons. Select on the field opens the keyboard.
    private var nameField: some View {
        HStack(spacing: 18) {
            TextField(naming == .rename ? "Name" : "My Look", text: $name)
                .focused($nameFocused)
                .onSubmit(commitName)
                .frame(width: 420)
                .accessibilityIdentifier("look.name")
            Button(naming == .rename ? "Rename" : "Save", action: commitName)
                .accessibilityIdentifier("look.name.save")
            Button("Cancel") { naming = nil }
        }
        .buttonStyle(CompactButtonStyle())
        .focusSection()
        .onAppear { nameFocused = true }
    }

    private var presetActions: some View {
        HStack(spacing: 18) {
            if presets.edits != nil, !presets.active.isBuiltIn {
                Button("Save") { presets.saveEdits() }
                    .accessibilityIdentifier("look.save")
            }
            Button("Save as New") { startNaming(.new) }
                .accessibilityIdentifier("look.saveAsNew")
            if presets.edits != nil {
                Button("Discard") { presets.discardEdits() }
                    .accessibilityIdentifier("look.discard")
            }
            if !presets.active.isBuiltIn {
                Button("Rename") { startNaming(.rename) }
                    .accessibilityIdentifier("look.rename")
                Button("Delete") { confirmingDelete = true }
                    .accessibilityIdentifier("look.delete")
            }
        }
        .buttonStyle(CompactButtonStyle())
        .focusSection()
    }

    private func colourSection(_ look: Preset) -> some View {
        section("Colour") {
            OptionRow(title: "Palette", value: look.palette.title, id: "look.option.palette") {
                presets.edit { $0.palette = $0.palette.next }
            }
            OptionRow(title: "Background", value: look.background.title, id: "look.option.background") {
                presets.edit { $0.background = $0.background.next }
            }
            AccentPicker(selected: look.accent) { accent in presets.edit { $0.accent = accent } }
        }
    }

    private func cardsSection(_ look: Preset) -> some View {
        section("Cards") {
            Group {
                OptionRow(title: "Size", value: look.posterSize.title, id: "look.option.posterSize") {
                    presets.edit { $0.posterSize = $0.posterSize.next }
                }
                OptionRow(title: "Titles", value: look.captions.title, id: "look.option.titles") {
                    presets.edit { $0.captions = $0.captions.next }
                }
                OptionRow(title: "Rows of Titles", value: look.cards.titles.title, id: "look.option.cards.titles") {
                    presets.edit { $0.cards.titles = $0.cards.titles.next }
                }
                OptionRow(title: "Continue Watching", value: look.cards.resume.title, id: "look.option.cards.resume") {
                    presets.edit { $0.cards.resume = $0.cards.resume.next }
                }
                OptionRow(title: "Trending", value: look.cards.numbersRanked ? "Top 10" : "Like Other Rows", id: "look.option.cards.ranked") {
                    presets.edit { $0.cards.numbersRanked.toggle() }
                }
                OptionRow(title: "Focus", value: look.focus.title, id: "look.option.focus") {
                    presets.edit { $0.focus = $0.focus.next }
                }
                OptionRow(title: "Corners", value: look.corners.title, id: "look.option.corners") {
                    presets.edit { $0.corners = $0.corners.next }
                }
            }
            .focused($focus, equals: .cards)
        }
    }

    private func layoutSection(_ look: Preset) -> some View {
        section("Layout") {
            OptionRow(title: "Navigation", value: look.navigation.title, id: "look.option.navigation") {
                presets.edit { $0.navigation = $0.navigation.next }
            }
            OptionRow(title: "Home Banner", value: look.hero.title, id: "look.option.hero") {
                presets.edit { $0.hero = $0.hero.next }
            }
            OptionRow(title: "Row Titles", value: look.rowTitles.title, id: "look.option.rowTitles") {
                presets.edit { $0.rowTitles = $0.rowTitles.next }
            }
            OptionRow(title: "Spacing", value: look.spacing.title, id: "look.option.spacing") {
                presets.edit { $0.spacing = $0.spacing.next }
            }
        }
    }

    private func homeSection(_ look: Preset) -> some View {
        section("Home Rows") {
            let available = session.home.rows.map(\.lookID)
            ForEach(look.home.ordered(available), id: \.self) { row in
                RowEditor(
                    title: title(of: row), isShown: !look.home.hidden.contains(row),
                    toggle: { presets.edit { $0.home.setHidden(row, !$0.home.hidden.contains(row)) } },
                    move: { offset in presets.edit { $0.home.move(row, by: offset, among: available) } }
                )
            }
        }
    }

    private func librariesSection(_ look: Preset) -> some View {
        section("Library Grids") {
            ForEach(session.libraries) { library in
                OptionRow(title: library.name, value: look.grids.style(for: library).title, id: "look.grid.\(library.name)") {
                    presets.edit { $0.grids.set($0.grids.style(for: library).next, for: library) }
                }
                .focused($focus, equals: .grid(library))
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 32, weight: .semibold))
            content()
        }
    }

    // MARK: Helpers

    private func title(of row: HomeRowID) -> String {
        session.home.rows.first { $0.lookID == row }?.title ?? row.rawValue
    }

    /// A movie for the details preview, else whatever was added last.
    private var detailsSample: MediaItem? {
        let recent = session.home.items[.recentlyAdded] ?? []
        return recent.first { $0.kind == .movie } ?? recent.first
    }

    private func startNaming(_ kind: Naming) {
        name = kind == .rename ? presets.active.name : presets.edits == nil ? "\(presets.active.name) Copy" : ""
        naming = kind
    }

    private func commitName() {
        switch naming {
        case .new: presets.saveAsNew(named: name)
        case .rename: presets.rename(presets.activeID, to: name)
        case nil: break
        }
        naming = nil
    }

    fileprivate enum PreviewSubject: Equatable {
        case home
        case grid(Library)
        case details(MediaItem)

        init(_ control: Control?, current: PreviewSubject, sample: MediaItem?) {
            switch control {
            case .grid(let library): self = .grid(library)
            case .details: self = sample.map(PreviewSubject.details) ?? .home
            // Card options change grids as well as Home: keep a grid preview showing.
            case .cards: if case .grid = current { self = current } else { self = .home }
            case nil: self = .home
            }
        }

        var caption: String {
            switch self {
            case .home: "Home"
            case .grid(let library): library.name
            case .details(let item): item.name
            }
        }
    }

    /// The real screen at full size, scaled down and kept out of focus.
    private struct LookPreview: View {
        let subject: PreviewSubject
        private let scale = 0.44
        @Environment(Session.self) private var session

        var body: some View {
            ZStack {
                LookBackground()
                switch subject {
                case .home: HomeView().padding(.horizontal, 80).padding(.top, 60)
                case .grid(let library): LibraryGridView(library: library).padding(.horizontal, 100).padding(.top, 60)
                case .details(let item): DetailsView(item: item, store: session.store).id(item.id).padding(.horizontal, 80)
                }
            }
            .frame(width: 1920, height: 1080)
            .clipped()
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: 1920 * scale, height: 1080 * scale, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.15), lineWidth: 2))
            .disabled(true)
            .accessibilityHidden(true)
        }
    }
}

/// A full-width row that shows an option's value; Select moves to the next value.
private struct OptionRow: View {
    let title: String
    let value: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(value).fontWeight(.semibold)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small).opacity(0.6)
            }
        }
        .buttonStyle(RowStyle())
        .accessibilityIdentifier(id)
        .accessibilityValue(value)
    }
}

/// One Home row in the editor: shown or hidden, and buttons to move it.
private struct RowEditor: View {
    let title: String
    let isShown: Bool
    let toggle: () -> Void
    let move: (Int) -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: toggle) {
                HStack(spacing: 18) {
                    Image(systemName: isShown ? "checkmark.circle.fill" : "circle")
                    Text(title)
                    Spacer()
                    Text(isShown ? "Shown" : "Hidden").opacity(0.7)
                }
            }
            .buttonStyle(RowStyle())
            .accessibilityIdentifier("look.row.\(title)")
            .accessibilityValue(isShown ? "Shown" : "Hidden")
            Button { move(-1) } label: { Image(systemName: "arrow.up") }
                .buttonStyle(RowStyle(compact: true))
                .accessibilityIdentifier("look.row.\(title).up")
                .accessibilityLabel("Move \(title) up")
            Button { move(1) } label: { Image(systemName: "arrow.down") }
                .buttonStyle(RowStyle(compact: true))
                .accessibilityIdentifier("look.row.\(title).down")
                .accessibilityLabel("Move \(title) down")
        }
        .focusSection()
    }
}

/// The accents as swatches; the chosen one is ringed.
private struct AccentPicker: View {
    let selected: Accent
    let choose: (Accent) -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text("Accent").font(.system(size: 29))
            Spacer()
            ForEach(Accent.allCases, id: \.self) { accent in
                Button { choose(accent) } label: {
                    Circle().fill(accent.color).frame(width: 44, height: 44)
                }
                .buttonStyle(SwatchStyle(isSelected: accent == selected))
                .accessibilityIdentifier("look.accent.\(accent.rawValue)")
                .accessibilityLabel(accent.rawValue.capitalized)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 8)
        .focusSection()
    }
}

// MARK: Styles

private struct RowStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, compact: compact)
    }

    private struct Styled: View {
        let configuration: Configuration
        let compact: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.theme) private var theme

        var body: some View {
            configuration.label
                .font(.system(size: 29))
                .lineLimit(1)
                .padding(.horizontal, compact ? 22 : 28)
                .padding(.vertical, 18)
                .frame(maxWidth: compact ? nil : .infinity, alignment: .leading)
                .foregroundStyle(isFocused ? theme.onAccent : theme.text)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isFocused ? theme.accent : theme.surface))
                .scaleEffect(isFocused ? 1.03 : 1)
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

private struct ChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, isSelected: isSelected)
    }

    private struct Styled: View {
        let configuration: Configuration
        let isSelected: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.theme) private var theme

        var body: some View {
            HStack(spacing: 10) {
                if isSelected { Image(systemName: "checkmark").imageScale(.small) }
                configuration.label
            }
            .font(.system(size: 27, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .foregroundStyle(isFocused ? theme.onAccent : theme.text)
            .background(Capsule().fill(isFocused ? theme.accent : theme.surface.opacity(isSelected ? 2.2 : 1.2)))
            .overlay(Capsule().stroke(isSelected && !isFocused ? theme.accent : .clear, lineWidth: 3))
            .scaleEffect(isFocused ? 1.08 : 1)
            .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

private struct SwatchStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, isSelected: isSelected)
    }

    private struct Styled: View {
        let configuration: Configuration
        let isSelected: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .padding(6)
                .overlay(Circle().stroke(.white.opacity(isSelected ? 1 : 0), lineWidth: 4))
                .scaleEffect(isFocused ? 1.3 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.5 : 0), radius: 10, y: 6)
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

// MARK: Names

extension CaseIterable where Self: Equatable, AllCases.Index == Int {
    /// The next case, wrapping round: what Select on an option row moves to.
    var next: Self {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + 1) % all.count]
    }
}

extension GridStyle {
    var title: String { rawValue.capitalized }
}

extension PosterSize {
    var title: String { rawValue.capitalized }
}

extension DetailsStyle {
    var title: String { rawValue.capitalized }
}

extension Palette {
    var title: String { rawValue.capitalized }
}

extension Navigation {
    var title: String {
        switch self {
        case .tabBar: "Top Tabs"
        case .sideMenu: "Side Menu"
        }
    }
}

extension HeroStyle {
    var title: String { rawValue.capitalized }
}

extension CardShape {
    var title: String { rawValue.capitalized }
}

extension FocusEffect {
    var title: String {
        switch self {
        case .lift: "Lift"
        case .border: "Grow with Border"
        case .outline: "Outline"
        }
    }
}

extension Corners {
    var title: String { rawValue.capitalized }
}

extension RowTitleStyle {
    var title: String { rawValue.capitalized }
}

extension Spacing {
    var title: String { rawValue.capitalized }
}

extension Captions {
    var title: String {
        switch self {
        case .under: "Under"
        case .inside: "Inside"
        case .hidden: "Off"
        }
    }
}

extension BackgroundMode {
    var title: String {
        switch self {
        case .solid: "Solid"
        case .accentGradient: "Accent Gradient"
        case .focusedBackdrop: "Focused Backdrop"
        }
    }
}
