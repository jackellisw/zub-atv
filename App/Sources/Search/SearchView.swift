import Observation
import SeerrKit
import SwiftUI
import ZenCache
import ZenCore
import ZenDiscover
import ZenLook

/// One search box. The library answers from the cache on every keystroke; Seerr's TMDB
/// search follows once typing pauses, minus the titles the server already has.
@Observable @MainActor
final class SearchModel {
    var query = "" {
        didSet { if query != oldValue { search() } }
    }

    private(set) var library: [MediaItem] = []
    private(set) var tmdb: [DiscoverTitle] = []
    private(set) var searchingTMDB = false
    private(set) var failure: String?

    private let store: LibraryStore
    private let seerr: SeerrAccount
    private let discover: DiscoverModel
    @ObservationIgnored private var remote: Task<Void, Never>?

    init(session: Session) {
        store = session.store
        seerr = session.seerr
        discover = session.discover
    }

    var results: SearchResults {
        SearchResults(library: library, tmdb: tmdb, onServer: discover.onServer)
    }

    var canSearchTMDB: Bool { seerr.client != nil }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        library = text.isEmpty ? [] : (try? store.fetch(.search(text, limit: 40))) ?? []
        remote?.cancel()
        guard !text.isEmpty, canSearchTMDB else {
            tmdb = []
            searchingTMDB = false
            return
        }
        searchingTMDB = true
        let seerr = seerr
        remote = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            do {
                let page = try await seerr.call { try await $0.search(text) }
                guard !Task.isCancelled else { return }
                tmdb = page.items
                failure = nil
            } catch {
                guard !Task.isCancelled else { return }
                tmdb = []
                failure = SeerrAccount.describe(error)
            }
            searchingTMDB = false
        }
    }
}

struct SearchView: View {
    @State private var model: SearchModel
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look

    init(session: Session) {
        _model = State(initialValue: SearchModel(session: session))
    }

    var body: some View {
        let results = model.results
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 44) {
                if !results.library.isEmpty {
                    section("In your library", id: "search.library") {
                        ForEach(results.library) { PosterCard(item: $0, width: look.posterSize.homePosterWidth) }
                    }
                }
                if !results.elsewhere.isEmpty {
                    section("Not in your library", id: "search.elsewhere") {
                        ForEach(results.elsewhere) { TMDBPosterCard(title: $0, badge: TitleBadge($0.availability)) }
                    }
                }
                note
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .accessibilityIdentifier("search.results")
        .searchable(text: $model.query, prompt: "Movies and shows")
    }

    private func section(_ title: String, id: String, @ViewBuilder cards: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(theme.secondaryText)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 44) { cards() }
                    .padding(.vertical, 28)
            }
            .scrollClipDisabled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var note: some View {
        let typed = !model.query.trimmingCharacters(in: .whitespaces).isEmpty
        Group {
            if !typed {
                EmptyView()
            } else if !model.canSearchTMDB {
                Text("Sign in to Seerr in Settings to also find titles that aren't in your library.")
            } else if model.searchingTMDB {
                HStack(spacing: 14) {
                    ProgressView()
                    Text("Searching TMDB…")
                }
            } else if let failure = model.failure {
                Text(failure).foregroundStyle(theme.warning)
            } else if model.results.isEmpty {
                Text("Nothing matches “\(model.query)”.")
            }
        }
        .font(.system(size: 24))
        .foregroundStyle(theme.secondaryText)
    }
}
