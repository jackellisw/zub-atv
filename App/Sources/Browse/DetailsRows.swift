import SwiftUI
import ZenCore
import ZenLook

/// A titled row of cards under the details hero, like Home's rows. While its content
/// is on the way it holds blank `placeholder` cards, so nothing below moves when it lands.
struct Shelf<Content: View, Placeholder: View>: View {
    let title: String
    let id: String
    var loading = false
    @ViewBuilder var content: Content
    @ViewBuilder var placeholder: Placeholder

    var body: some View {
        CardRow(title: title, id: id) {
            if loading {
                ForEach(0..<6, id: \.self) { _ in placeholder }
            } else {
                content
            }
        }
        .focusSection()
    }
}

/// A round headshot, or the person's initials, with their name and role. Opens their titles.
struct PersonCard: View {
    let person: Person
    static let size: CGFloat = 150
    /// How much the card grows when focused.
    static let focusScale: CGFloat = 1.12
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationLink(value: person) {
            VStack(spacing: 14) {
                Headshot(person: person, size: Self.size, growth: Self.focusScale).overlay(FocusRing())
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
                    .scaleEffect(isFocused ? (configuration.isPressed ? 1.04 : PersonCard.focusScale) : 1, anchor: .top)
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

/// The blank card a loading row of titles holds, the same size as an `ItemCard`.
struct PosterPlaceholder: View {
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look

    var body: some View {
        let style = CardStyle(look, .titles)
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: style.radius, style: .continuous).fill(theme.surface).frame(width: style.width, height: style.height)
            if style.captions == .under { Text(" ").font(.system(size: 24)).hidden() }
        }
    }
}

struct Headshot: View {
    let person: Person
    let size: CGFloat
    /// How much bigger focus draws it.
    var growth: CGFloat = 1
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme

    var body: some View {
        ArtworkView(ref: person.image, pixelWidth: Int((size * scale * growth).rounded(.up)), growth: growth, label: person.name)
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

/// A score's source, as the details page marks it: IMDb's yellow tag, Rotten Tomatoes' red,
/// TMDB's blue, a star for the server's community rating.
struct RatingBadge: View {
    let source: RatingSource

    var body: some View {
        switch source {
        case .community:
            Image(systemName: "star.fill").accessibilityLabel(source.title)
        case .imdb: tag("IMDb", .black, on: Color(red: 0.96, green: 0.77, blue: 0.09))
        case .rottenTomatoes: tag("RT", .white, on: Color(red: 0.98, green: 0.2, blue: 0.04))
        case .rottenTomatoesAudience: tag("RT Audience", .white, on: Color(red: 0.98, green: 0.2, blue: 0.04))
        case .tmdb: tag("TMDB", .black, on: Color(red: 0.0, green: 0.71, blue: 0.89))
        }
    }

    private func tag(_ text: String, _ ink: Color, on fill: Color) -> some View {
        Text(text)
            .font(.system(size: 18, weight: .heavy))
            .foregroundStyle(ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(fill))
            .fixedSize()
            .accessibilityLabel(source.title)
    }
}

/// The foot of the details page, as Infuse's: the server and the file's name on the left, and
/// on the right its size, codecs, bitrate and frame rate, for the file Play starts.
struct FileFooter: View {
    let server: String
    let format: MediaFormat
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 40) {
            VStack(alignment: .leading, spacing: 8) {
                Text("on \(server)")
                    .foregroundStyle(theme.secondaryText)
                if let name = format.file.name {
                    Text(name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 40)
            HStack(spacing: 24) {
                ForEach(format.fileFacts, id: \.self) { Text($0) }
            }
            .fixedSize()
        }
        .font(.system(size: 22, weight: .medium))
        .foregroundStyle(theme.text.opacity(0.85))
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("details.file")
    }
}

/// A person's movies and shows in the library, newest first, in a row each.
struct PersonView: View {
    let person: Person
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme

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
        .background { LookBackground() }
        .toolbar(.hidden, for: .tabBar)
        .task(id: person.id) { await session.extras.loadTitles(featuring: person.id) }
    }

    @ViewBuilder
    private func row(_ title: String, kind: ItemKind, titles: [MediaItem]?) -> some View {
        let items = titles?.filter { $0.kind == kind } ?? []
        if titles == nil || !items.isEmpty {
            Shelf(title: title, id: "person.\(kind.rawValue)", loading: titles == nil) {
                ForEach(items) { ItemCard(item: $0) }
            } placeholder: {
                PosterPlaceholder()
            }
        }
    }
}
