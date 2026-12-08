import Foundation

/// The server's master playlist for a copy remux, cut down to the variants that copy.
///
/// For an HDR file Jellyfin adds variants for older players that turn stream copy off
/// (`AllowVideoStreamCopy=false`: H.264 SDR always, HEVC or AV1 SDR when the server may encode
/// them) at the same bandwidth, so AVPlayer could pick one and the server would re-encode.
/// Profile 5 also gets an hvc1-labelled copy of its dvh1 variant at the same URI; the first,
/// spec-compliant entry stays. URIs become absolute, because the playlist reaches AVPlayer
/// through a custom scheme and everything it names must load over plain HTTP.
enum CopyOnlyMaster {
    static func trim(_ playlist: String, base: URL) -> String {
        var out: [String] = []
        var seen: Set<String> = []
        var lines = playlist.components(separatedBy: .newlines).makeIterator()
        while let line = lines.next() {
            guard line.hasPrefix("#EXT-X-STREAM-INF") else {
                out.append(line.hasPrefix("#") ? absoluteAttributes(line, base: base) : absolute(line, base: base))
                continue
            }
            guard let uri = lines.next() else { break }
            guard uri.range(of: "AllowVideoStreamCopy=false", options: .caseInsensitive) == nil, seen.insert(uri).inserted else { continue }
            out += [absoluteAttributes(line, base: base), absolute(uri, base: base)]
        }
        return out.joined(separator: "\n")
    }

    /// The media playlist of the first variant in a trimmed master.
    static func firstVariant(_ trimmed: String) -> URL? {
        let lines = trimmed.components(separatedBy: "\n")
        guard let info = lines.firstIndex(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }), info + 1 < lines.count else { return nil }
        return URL(string: lines[info + 1])
    }

    private static func absolute(_ uri: String, base: URL) -> String {
        guard !uri.isEmpty, let url = URL(string: uri, relativeTo: base) else { return uri }
        return url.absoluteString
    }

    private static func absoluteAttributes(_ line: String, base: URL) -> String {
        line.replacing(/URI="([^"]*)"/) { match in "URI=\"\(absolute(String(match.1), base: base))\"" }
    }
}
