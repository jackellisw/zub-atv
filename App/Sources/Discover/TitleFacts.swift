import SeerrKit
import SwiftUI

/// Rotten Tomatoes' critics and audience, IMDb's and TMDB's scores, as text badges: the ones
/// known for the title.
struct TitleScores: View {
    let ratings: TitleRatings?
    /// TMDB's average vote out of 10.
    let tmdb: Double?

    var body: some View {
        let scores: [(String, String)] = [
            ratings?.critics.map { ("Critics", "\(Int($0.rounded()))%") },
            ratings?.audience.map { ("Audience", "\(Int($0.rounded()))%") },
            ratings?.imdb.map { ("IMDb", $0.formatted(.number.precision(.fractionLength(1)))) },
            tmdb.map { ("TMDB", $0.formatted(.number.precision(.fractionLength(1)))) },
        ].compactMap { $0 }
        if !scores.isEmpty {
            HStack(spacing: 28) {
                ForEach(scores, id: \.0) { source, score in
                    HStack(spacing: 10) {
                        Text(source.uppercased())
                            .font(.system(size: 15, weight: .heavy))
                            .kerning(0.6)
                            .foregroundStyle(.black.opacity(0.85))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.88)))
                        Text(score)
                            .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("title.score.\(source)")
                }
            }
        }
    }
}

/// One person: a round photo, or initials, with their name and part. Focus lifts it, so the
/// row scrolls under the remote.
struct CreditCard: View {
    let credit: Credit
    static let size: CGFloat = 150
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme

    var body: some View {
        Button {} label: {
            VStack(spacing: 14) {
                RemoteImage(image: credit.photo, pixelWidth: Int((Self.size * scale * Lift.scale).rounded(.up)), growth: Lift.scale)
                    .overlay {
                        if credit.photo == nil {
                            Text(initials)
                                .font(.system(size: Self.size * 0.32, weight: .semibold))
                                .foregroundStyle(theme.secondaryText)
                        }
                    }
                    .frame(width: Self.size, height: Self.size)
                    .clipShape(Circle())
                VStack(spacing: 2) {
                    Text(credit.name)
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(theme.text)
                    Text(part)
                        .font(.system(size: 20))
                        .foregroundStyle(theme.secondaryText)
                }
                .lineLimit(1)
                .frame(width: Self.size + 40)
            }
        }
        .buttonStyle(Lift())
        .accessibilityLabel("\(credit.name), \(part)")
    }

    private var part: String {
        switch credit.role {
        case .creator: "Creator"
        case .director: "Director"
        case .writer: "Writer"
        case .actor(let character): character ?? " "
        }
    }

    private var initials: String {
        credit.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }

    /// Grows the whole card, ringed in the accent, instead of the system's square highlight.
    private struct Lift: ButtonStyle {
        static let scale: CGFloat = 1.12

        func makeBody(configuration: Configuration) -> some View {
            Styled(configuration: configuration)
        }

        private struct Styled: View {
            let configuration: Configuration
            @Environment(\.isFocused) private var isFocused
            @Environment(\.theme) private var theme

            var body: some View {
                configuration.label
                    .overlay(alignment: .top) {
                        Circle().strokeBorder(theme.accent, lineWidth: isFocused ? 5 : 0).frame(width: CreditCard.size, height: CreditCard.size)
                    }
                    .scaleEffect(isFocused ? Lift.scale : 1, anchor: .top)
                    .animation(.easeOut(duration: 0.16), value: isFocused)
            }
        }
    }
}

/// The facts TMDB keeps about a title, in columns of label over value: dates, who made it,
/// where it aired, language and money. A button that does nothing, so the remote can scroll
/// down to it.
struct TitleAbout: View {
    let details: TitleDetails
    @Environment(\.theme) private var theme

    var body: some View {
        let computedFacts = facts
        Button {} label: { panel(computedFacts) }
            .buttonStyle(Panel())
            .accessibilityLabel(([details.tagline].compactMap { $0 } + computedFacts.map { "\($0.label): \($0.value)" }).joined(separator: ". "))
            .accessibilityIdentifier("title.about")
    }

    private func panel(_ facts: [Fact]) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            if let tagline = details.tagline {
                Text(tagline)
                    .font(.system(size: 30, weight: .semibold).italic())
            }
            VStack(alignment: .leading, spacing: 30) {
                ForEach(Array(stride(from: 0, to: facts.count, by: 3)), id: \.self) { start in
                    HStack(alignment: .top, spacing: 40) {
                        ForEach(start..<start + 3, id: \.self) { index in
                            if index < facts.count {
                                let fact = facts[index]
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(fact.label.uppercased())
                                        .font(.system(size: 19, weight: .bold))
                                        .kerning(0.8)
                                        .foregroundStyle(theme.secondaryText)
                                    Text(fact.value)
                                        .font(.system(size: 25, weight: .medium))
                                        .lineLimit(3)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            }
                        }
                    }
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A quiet panel that brightens under focus, with no lift.
    private struct Panel: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            Styled(configuration: configuration)
        }

        private struct Styled: View {
            let configuration: Configuration
            @Environment(\.isFocused) private var isFocused
            @Environment(\.theme) private var theme

            var body: some View {
                configuration.label
                    .foregroundStyle(theme.text)
                    .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(theme.surface.opacity(isFocused ? 0.75 : 0.4)))
                    .animation(.easeOut(duration: 0.16), value: isFocused)
            }
        }
    }

    private struct Fact {
        let label: String
        let value: String
    }

    private var facts: [Fact] {
        let isShow = details.summary.mediaType == .tv
        var creators: [String] = []
        var directors: [String] = []
        var writers: [String] = []
        for credit in details.credits {
            switch credit.role {
            case .creator: creators.append(credit.name)
            case .director: directors.append(credit.name)
            case .writer: writers.append(credit.name)
            case .actor: break
            }
        }
        let entries: [(String, String?)] = [
            (isShow ? "First Aired" : "Released", details.summary.releaseDate.flatMap(Self.date)),
            ("Last Aired", details.nextAirDate == nil ? details.lastAirDate.flatMap(Self.date) : nil),
            ("Next Episode", details.nextAirDate.flatMap(Self.date)),
            // A movie's date already says it is out.
            ("Status", details.status == "Released" ? nil : details.status),
            ("Created By", creators.joined(separator: ", ")),
            ("Directed By", directors.joined(separator: ", ")),
            ("Written By", writers.joined(separator: ", ")),
            (isShow ? "Network" : "Studio", details.studios.prefix(3).joined(separator: ", ")),
            ("Episodes", details.episodeCount.map { count in
                let seasons = details.seasons.count
                return "\(count) in \(seasons == 1 ? "1 season" : "\(seasons) seasons")"
            }),
            ("Original Language", details.originalLanguage.flatMap { Locale.current.localizedString(forLanguageCode: $0) }),
            ("Genres", details.genres.joined(separator: ", ")),
            ("Budget", details.budget.map(Self.money)),
            ("Box Office", details.revenue.map(Self.money)),
        ]
        return entries.compactMap { label, value in value.flatMap { $0.isEmpty ? nil : Fact(label: label, value: $0) } }
    }

    /// "20 January 2008" from TMDB's "2008-01-20".
    private static func date(_ text: String) -> String? {
        (try? Date(String(text.prefix(10)), strategy: .iso8601.year().month().day()))?.formatted(date: .long, time: .omitted)
    }

    /// "$63M".
    private static func money(_ dollars: Int) -> String {
        dollars.formatted(.currency(code: "USD").notation(.compactName).precision(.significantDigits(1...3)))
    }
}
