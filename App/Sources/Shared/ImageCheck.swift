import Observation
import SwiftUI
import ZenCore
import os

/// Debug builds: whether each image on screen has at least the pixels it covers, focus growth
/// included. An image short of them because the app asked for too few is logged once (category
/// image-check) and listed where UI tests read it when the app is launched with `-image-check`.
/// One short because its source has no more pixels is counted apart: no request can fix it.
@MainActor @Observable
final class ImageCheck {
    static let shared = ImageCheck()
    /// Shows the tally over every screen, for UI tests.
    static let shows = CommandLine.arguments.contains("-image-check")

    private(set) var checked: Set<String> = []
    /// One line per image drawn larger than its pixels, in the order they were found.
    private(set) var undersized: [String] = []
    private(set) var sourceLimited: Set<String> = []
    @ObservationIgnored private var logged: Set<String> = []
    private static let log = Logger(subsystem: "io.github.jackellisw.zenmedia", category: "image-check")

    /// Checks an image drawn at `points`, grown by `growth` when focused, on a screen of `scale`.
    /// - Parameters:
    ///   - id: names the image in the log; each id is logged once.
    ///   - decoded: the image's size in pixels.
    ///   - requestedWidth: the pixels wide the app asked for. A narrower image came from a smaller source.
    ///   - fill: the image covers `points` and is cropped; otherwise it fits inside them.
    static func check(_ id: String, decoded: CGSize, requestedWidth: Int, points: CGSize, scale: CGFloat, growth: CGFloat = 1, fill: Bool = true) {
        #if DEBUG
        guard decoded.width > 0, decoded.height > 0, points.width > 0, points.height > 0 else { return }
        let needed = CGSize(width: points.width * scale * growth, height: points.height * scale * growth)
        let ratios = (needed.width / decoded.width, needed.height / decoded.height)
        let upscale = fill ? max(ratios.0, ratios.1) : min(ratios.0, ratios.1)
        shared.record(id, upscale: upscale, sourceLimited: Int(decoded.width) < requestedWidth - 1) {
            String(
                format: "%@: decoded %.0fx%.0f px, drawn %.0fx%.0f pt x%g x%.3g = %.0fx%.0f px, upscaled %.2fx, requested %d px wide",
                id, decoded.width, decoded.height, points.width, points.height, scale, growth, needed.width, needed.height, upscale, requestedWidth
            )
        }
        #endif
    }

    private func record(_ id: String, upscale: CGFloat, sourceLimited isSourceLimited: Bool, line: () -> String) {
        // Inserting a known id would still redraw the tally.
        if !checked.contains(id) { checked.insert(id) }
        // A pixel of slack for sizes rounded to whole pixels.
        guard upscale > 1.01, !logged.contains(id) else { return }
        logged.insert(id)
        let line = line()
        if isSourceLimited {
            sourceLimited.insert(id)
            Self.log.notice("source-limited \(line, privacy: .public)")
        } else {
            undersized.append(line)
            Self.log.error("undersized \(line, privacy: .public)")
        }
    }
}

extension ImageRef {
    /// Names the image in the check's log.
    var checkID: String { "\(item.rawValue)/\(kind.rawValue)" }
}

extension View {
    /// Debug builds: checks `image` against the size this view is drawn at when `-image-check` is active.
    @ViewBuilder
    func imageCheck(_ id: String?, _ image: CGImage?, requestedWidth: Int, growth: CGFloat = 1, fill: Bool = true) -> some View {
        #if DEBUG
        if ImageCheck.shows {
            modifier(ImageCheckModifier(id: id, decoded: image.map { CGSize(width: $0.width, height: $0.height) }, requestedWidth: requestedWidth, growth: growth, fill: fill))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private struct ImageCheckModifier: ViewModifier {
    let id: String?
    let decoded: CGSize?
    let requestedWidth: Int
    let growth: CGFloat
    let fill: Bool
    @State private var points = CGSize.zero
    @Environment(\.displayScale) private var scale

    private struct Input: Equatable {
        var id: String?
        var decoded: CGSize?
        var points: CGSize
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self, of: \.size) { points = $0 }
            .onChange(of: Input(id: id, decoded: decoded, points: points), initial: true) { _, input in
                guard let id = input.id, let decoded = input.decoded else { return }
                ImageCheck.check(id, decoded: decoded, requestedWidth: requestedWidth, points: input.points, scale: scale, growth: growth, fill: fill)
            }
    }
}

/// The check's tally in a corner of every screen, when launched with `-image-check`.
struct ImageCheckReport: View {
    var body: some View {
        if ImageCheck.shows {
            let check = ImageCheck.shared
            Text("checked \(check.checked.count) undersized \(check.undersized.count) source-limited \(check.sourceLimited.count)")
                .font(.system(size: 16).monospacedDigit())
                .foregroundStyle(.white)
                .padding(6)
                .background(.black.opacity(0.6))
                .accessibilityIdentifier("image-check")
                .accessibilityValue(check.undersized.joined(separator: "\n"))
        }
    }
}
