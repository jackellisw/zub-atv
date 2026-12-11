import SwiftUI
import ZenCore

/// A fact about a title the details page shows under its overview.
enum DetailsFact: String, CaseIterable, Sendable {
    case director, writers, studio, country, status, years

    var title: String {
        switch self {
        case .director: "Director"
        case .writers: "Writers"
        case .studio: "Studio"
        case .country: "Country"
        case .status: "Status"
        case .years: "Years"
        }
    }

    /// The fact's label and value for `item`, or nil when the server has nothing to say.
    func entry(_ item: MediaItem, people: [Person], facts: TitleFacts) -> (label: String, value: String)? {
        func names(_ kind: Person.Kind) -> String? {
            let names = people.filter { $0.kind == kind }.prefix(3).map(\.name)
            return names.isEmpty ? nil : names.joined(separator: ", ")
        }
        func list(_ values: [String]) -> String? { values.isEmpty ? nil : values.prefix(2).joined(separator: ", ") }
        let isShow = item.kind == .series
        let value: String? = switch self {
        case .director: names(.director)
        case .writers: names(.writer)
        case .studio: list(facts.studios)
        case .country: list(facts.countries)
        case .status: facts.status.map { $0 == .ended ? "Ended" : "Continuing" }
        case .years: isShow ? item.year.map { start in facts.endYear.map { "\(start)–\($0)" } ?? (facts.status == .continuing ? "\(start)–" : "\(start)") } : nil
        }
        let label = switch self {
        case .studio: isShow ? "Network" : "Studio"
        case .director where people.count(where: { $0.kind == .director }) > 1: "Directors"
        default: title
        }
        return value.map { (label, $0) }
    }
}

/// Where a score comes from: the server's own ratings, or Seerr's from TMDB, IMDb and Rotten Tomatoes.
enum RatingSource: String, CaseIterable, Sendable {
    case imdb, rottenTomatoes, rottenTomatoesAudience, tmdb, community

    var title: String {
        switch self {
        case .imdb: "IMDb"
        case .rottenTomatoes: "Rotten Tomatoes Critics"
        case .rottenTomatoesAudience: "Rotten Tomatoes Audience"
        case .tmdb: "TMDB"
        case .community: "Community Rating"
        }
    }

    /// The score as the page writes it, or nil when no source has one. The server's critic
    /// rating is Rotten Tomatoes' critics' score, which Seerr's replaces when it has one.
    func score(_ item: MediaItem, _ external: ExternalRatings?) -> String? {
        let tenths = { (value: Double) in value.formatted(.number.precision(.fractionLength(1))) }
        let percent = { (value: Double) in "\(Int(value.rounded()))%" }
        return switch self {
        case .imdb: external?.imdb.map(tenths)
        case .rottenTomatoes: (external?.critics ?? item.criticRating).map(percent)
        case .rottenTomatoesAudience: external?.audience.map(percent)
        case .tmdb: external?.tmdb.map(tenths)
        case .community: item.communityRating.map(tenths)
        }
    }
}

/// Seerr's scores for a title, from TMDB, IMDb and Rotten Tomatoes. IMDb's is for movies only.
struct ExternalRatings: Hashable, Sendable {
    var critics: Double?
    var audience: Double?
    var imdb: Double?
    var tmdb: Double?
}

/// One thing the details page can show or leave out, set in Settings.
enum DetailsField: Hashable, Sendable {
    case fact(DetailsFact)
    case rating(RatingSource)
    /// The file information footer.
    case file

    static let all: [DetailsField] = DetailsFact.allCases.map(fact) + RatingSource.allCases.map(rating) + [.file]

    var key: String {
        switch self {
        case .fact(let fact): "fact.\(fact.rawValue)"
        case .rating(let source): "rating.\(source.rawValue)"
        case .file: "file"
        }
    }

    var title: String {
        switch self {
        case .fact(let fact): fact.title
        case .rating(let source): source.title
        case .file: "File Information"
        }
    }
}

/// Which `DetailsField`s the page leaves out; everything shows by default. Stored as the hidden
/// fields' keys, so a field added later shows until it is turned off.
struct DetailsFields: RawRepresentable, Hashable, Sendable {
    static let key = "details.hiddenFields"

    var hidden: Set<DetailsField> = []

    init() {}

    init(rawValue: String) {
        let keys = Set(rawValue.split(separator: ",").map(String.init))
        hidden = Set(DetailsField.all.filter { keys.contains($0.key) })
    }

    var rawValue: String { DetailsField.all.filter(hidden.contains).map(\.key).joined(separator: ",") }

    func shows(_ field: DetailsField) -> Bool { !hidden.contains(field) }

    mutating func toggle(_ field: DetailsField) {
        if hidden.contains(field) { hidden.remove(field) } else { hidden.insert(field) }
    }
}

/// Settings > Details Page: a chip for each field, ringed while it shows.
struct DetailsSettingsSection: View {
    @AppStorage(DetailsFields.key) private var fields = DetailsFields()
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Details Page")
                .font(.system(size: 29))
                .foregroundStyle(theme.secondaryText)
            group("Facts", DetailsFact.allCases.map(DetailsField.fact) + [.file])
            group("Ratings", RatingSource.allCases.map(DetailsField.rating))
        }
    }

    private func group(_ title: String, _ group: [DetailsField]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
            Text(title)
                .font(.system(size: 26, weight: .semibold))
                .frame(width: 120, alignment: .leading)
            ForEach(group, id: \.self) { field in
                let shown = fields.shows(field)
                Button { fields.toggle(field) } label: {
                    Label(field.title, systemImage: shown ? "checkmark.circle.fill" : "circle")
                }
                .accessibilityIdentifier("settings.details.\(field.key)")
                .accessibilityValue(shown ? "On" : "Off")
            }
            }
            .padding(.vertical, 8)
        }
        .scrollClipDisabled()
        .buttonStyle(CompactButtonStyle())
        .focusSection()
    }
}
