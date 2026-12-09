import SwiftUI
import ZenCore
import ZenLook

/// A titled horizontal row under the details hero, like Home's rows. While its content
/// is on the way it holds `placeholders` blank cards, so nothing below moves when it lands.
struct Shelf<Content: View, Placeholder: View>: View {
    let title: String
    let id: String
    var loading = false
    @ViewBuilder var content: Content
    @ViewBuilder var placeholder: Placeholder
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(theme.secondaryText)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 44) {
                    if loading {
                        ForEach(0..<6, id: \.self) { _ in placeholder }
                    } else {
                        content
                    }
                }
                .padding(.vertical, 28)
            }
            .scrollClipDisabled()
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}

/// A round headshot, or the person's initials, with their name and role. Opens their titles.
struct PersonCard: View {
    let person: Person
    static let size: CGFloat = 150
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink(value: person) {
            VStack(spacing: 14) {
                Headshot(person: person, size: Self.size).overlay(FocusRing())
                VStack(spacing: 2) {
                    Text(person.name)
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(theme.text)
                    Text(person.role ?? " ")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.secondaryText)
                }
                .lineLimit(1)
                .frame(width: Self.size + 40)
            }
        }
        .buttonStyle(Lift())
        .accessibilityLabel([person.name, person.role].compactMap { $0 }.joined(separator: ", "))
    }

    private struct FocusRing: View {
        @Environment(\.isFocused) private var isFocused
        @Environment(\.theme) private var theme

        var body: some View {
            Circle().strokeBorder(theme.accent, lineWidth: isFocused ? 5 : 0)
        }
    }

    /// The system's borderless highlight is a rounded square, which sits badly behind a round
    /// headshot; this lifts the whole card instead.
    private struct Lift: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            Styled(configuration: configuration)
        }

        private struct Styled: View {
            let configuration: Configuration
            @Environment(\.isFocused) private var isFocused

            var body: some View {
                configuration.label
                    .scaleEffect(isFocused ? (configuration.isPressed ? 1.04 : 1.12) : 1, anchor: .top)
                    .shadow(color: .black.opacity(isFocused ? 0.5 : 0), radius: 16, y: 10)
                    .animation(.easeOut(duration: 0.16), value: isFocused)
                    .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            }
        }
    }
}

/// The blank card a loading cast row holds, the same size as a `PersonCard`.
struct PersonPlaceholder: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 14) {
            Circle().fill(theme.surface).frame(width: PersonCard.size, height: PersonCard.size)
            Text(" \n ").font(.system(size: 23)).hidden()
        }
        .frame(width: PersonCard.size + 40)
    }
}

/// The blank card a loading poster row holds, the same size as a `PosterCard`.
struct PosterPlaceholder: View {
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look

    var body: some View {
        let width = look.posterSize.homePosterWidth
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface).frame(width: width, height: width * 1.5)
            if look.captions != .hidden { Text(" ").font(.system(size: 24)).hidden() }
        }
    }
}

struct Headshot: View {
    let person: Person
    let size: CGFloat
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme

    var body: some View {
        ArtworkView(ref: person.image, pixelWidth: Int(size * scale), label: person.name)
            .overlay {
                if person.image == nil {
                    Text(person.initials)
                        .font(.system(size: size * 0.32, weight: .semibold))
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}

/// An outlined badge on the details page's facts line: the official rating, or a format
/// such as 4K, Dolby Vision or Dolby Atmos.
struct FactBadge: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(theme.secondaryText, lineWidth: 2))
    }
}

/// A person's movies and shows in the library, newest first, in a row each.
struct PersonView: View {
    let person: Person
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look

    var body: some View {
        let titles = session.extras.titles[person.id]
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 48) {
                    Headshot(person: person, size: 220)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(person.name)
                            .font(.system(size: 64, weight: .bold))
                            .accessibilityIdentifier("person.name")
                        if let titles {
                            Text(titles.count == 1 ? "1 title in your library" : "\(titles.count) titles in your library")
                                .font(.system(size: 26, weight: .medium))
                                .foregroundStyle(theme.secondaryText)
                        }
                    }
                }
                .padding(.top, 40)
                row("Movies", kind: .movie, titles: titles)
                row("TV Shows", kind: .series, titles: titles)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background(theme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .task(id: person.id) { await session.extras.loadTitles(featuring: person.id) }
    }

    @ViewBuilder
    private func row(_ title: String, kind: ItemKind, titles: [MediaItem]?) -> some View {
        let items = titles?.filter { $0.kind == kind } ?? []
        if titles == nil || !items.isEmpty {
            Shelf(title: title, id: "person.\(kind.rawValue)", loading: titles == nil) {
                ForEach(items) { PosterCard(item: $0, width: look.posterSize.homePosterWidth) }
            } placeholder: {
                PosterPlaceholder()
            }
        }
    }
}
