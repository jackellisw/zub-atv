import SeerrKit
import SwiftUI
import ZenDiscover

/// Requesting a title through Seerr, one question at a time: which seasons (all, to start
/// with), then the quality profile and the folder, each starting at Seerr's default, then a
/// last look before Request. `RequestFlow` decides which questions this user gets. Menu
/// steps back, and closes the sheet from the first step.
struct RequestSheet: View {
    let title: String
    let send: (RequestDraft) -> Void
    @State private var flow: RequestFlow
    @FocusState private var focus: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    init(title: String, flow: RequestFlow, send: @escaping (RequestDraft) -> Void) {
        self.title = title
        self.send = send
        _flow = State(initialValue: flow)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 8) {
                Text(heading)
                    .font(.system(size: 44, weight: .bold))
                    .accessibilityIdentifier("request.step")
                Text(caption)
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(theme.secondaryText)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 6) {
                    content
                }
                .padding(SourceRowStyle.inset)
            }
            .scrollClipDisabled()
            footer
        }
        .padding(.horizontal, 20)
        .frame(width: 1100, height: 800, alignment: .topLeading)
        .defaultFocus($focus, defaultFocus)
        .onChange(of: flow.step) {
            // The new step's rows replace the old ones first.
            Task { focus = defaultFocus }
        }
        .onExitCommand {
            if !flow.goBack() { dismiss() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("request.sheet")
    }

    // MARK: Steps

    private var heading: String {
        switch flow.step {
        case .seasons: "Which Seasons?"
        case .server: "Which Server?"
        case .profile: "Which Quality?"
        case .rootFolder: "Where To?"
        case .confirm: "Request \(title)?"
        }
    }

    private var caption: String {
        let position = flow.steps.firstIndex(of: flow.step).map { "Step \($0 + 1) of \(flow.steps.count)" } ?? ""
        let detail = switch flow.step {
        case .seasons: "\(title): all seasons, or pick the ones you want."
        case .server: "The server that downloads it."
        case .profile: "The quality profile \(flow.server?.server.name ?? "the server") downloads it in."
        case .rootFolder: "The folder \(flow.server?.server.name ?? "the server") saves it to."
        case .confirm: "Seerr sends this to \(flow.server?.server.name ?? "its default server")."
        }
        return "\(position)  ·  \(detail)"
    }

    @ViewBuilder
    private var content: some View {
        switch flow.step {
        case .seasons:
            row("All Seasons", detail: nil, chosen: flow.seasonSelection == .all, id: "request.all") { flow.chooseAllSeasons() }
            ForEach(flow.seasons, id: \.number) { (season: SeasonInfo) in
                let open = season.availability.canRequest
                // A season already requested or available shows its status instead.
                let detail = open ? episodes(season.episodeCount) : TitleBadge(season.availability)?.label
                row(season.name, detail: detail, chosen: open && chosen(season.number), id: "request.season.\(season.number)") {
                    flow.toggleSeason(season.number)
                }
                .disabled(!open)
            }
        case .server:
            ForEach(flow.servers, id: \.server.id) { options in
                row(options.server.name, detail: options.server.isDefault ? "Default" : nil,
                    chosen: flow.server?.server.id == options.server.id, id: "request.server.\(options.server.id)") {
                    flow.chooseServer(options.server.id)
                }
            }
        case .profile:
            ForEach(flow.server?.profiles ?? []) { profile in
                row(profile.name, detail: flow.seerrDefault?.profile == profile.id ? "Default" : nil,
                    chosen: flow.destination?.profile == profile.id, id: "request.profile.\(profile.id)") {
                    flow.chooseProfile(profile.id)
                }
            }
        case .rootFolder:
            ForEach(flow.server?.rootFolders ?? []) { folder in
                let free = folder.freeSpace.map { "\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)) free" }
                row(folder.path, detail: [flow.seerrDefault?.rootFolder == folder.path ? "Default" : nil, free].compactMap { $0 }.joined(separator: "  ·  "),
                    chosen: flow.destination?.rootFolder == folder.path, id: "request.folder.\(folder.path)") {
                    flow.chooseRootFolder(folder.path)
                }
            }
        case .confirm:
            summary
        }
    }

    /// What goes to Seerr, one line per answer.
    @ViewBuilder
    private var summary: some View {
        if flow.mediaType == .tv { fact("Seasons", seasonsLabel) }
        if let server = flow.server, let destination = flow.destination {
            if flow.servers.count > 1 { fact("Server", server.server.name) }
            fact("Quality", server.profiles.first { $0.id == destination.profile }?.name ?? "")
            fact("Location", destination.rootFolder)
        } else {
            fact("Quality and location", "Seerr's defaults")
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 22) {
            switch flow.step {
            case .seasons:
                Button("Next") { flow.advance() }
                    .disabled(!flow.canAdvance)
                    .focused($focus, equals: "request.next")
                    .accessibilityIdentifier("request.next")
            case .confirm:
                Button {
                    send(flow.draft)
                    dismiss()
                } label: {
                    Label("Request", systemImage: "plus")
                }
                .buttonStyle(CompactButtonStyle(prominent: true))
                .focused($focus, equals: "request.send")
                .accessibilityIdentifier("request.send")
            default:
                EmptyView()
            }
        }
        .buttonStyle(CompactButtonStyle())
        .focusSection()
    }

    /// Where focus lands on each step: Next with All chosen, the current answer of a list, Request at the end.
    private var defaultFocus: String {
        switch flow.step {
        case .seasons: "request.next"
        case .server: "request.server.\(flow.destination?.server ?? 0)"
        case .profile: "request.profile.\(flow.destination?.profile ?? 0)"
        case .rootFolder: "request.folder.\(flow.destination?.rootFolder ?? "")"
        case .confirm: "request.send"
        }
    }

    // MARK: Pieces

    private func row(_ name: String, detail: String?, chosen: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 18) {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                Text(name)
                Spacer()
                if let detail, !detail.isEmpty { Text(detail).opacity(0.7) }
            }
            .font(.system(size: 27, weight: .medium))
        }
        .buttonStyle(SourceRowStyle())
        .focused($focus, equals: id)
        .accessibilityIdentifier(id)
        .accessibilityValue(chosen ? "chosen" : "")
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(name)
                .foregroundStyle(theme.secondaryText)
                .frame(width: 300, alignment: .leading)
            Text(value)
                .accessibilityIdentifier("request.summary.\(name)")
        }
        .font(.system(size: 29, weight: .medium))
        .padding(.vertical, 10)
    }

    private func chosen(_ season: Int) -> Bool {
        switch flow.seasonSelection {
        case .all: true
        case .some(let numbers): numbers.contains(season)
        }
    }

    private var seasonsLabel: String {
        switch flow.seasonSelection {
        case .all: "All seasons"
        case .some(let numbers):
            (numbers.count == 1 ? "Season " : "Seasons ") + numbers.sorted().map(String.init).joined(separator: ", ")
        }
    }

    private func episodes(_ count: Int) -> String {
        count == 1 ? "1 episode" : "\(count) episodes"
    }
}
