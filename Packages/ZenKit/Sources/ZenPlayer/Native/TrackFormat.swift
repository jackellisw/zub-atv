import CoreMedia
import Foundation
import ZenCore

/// What the format description of a track AVPlayer is decoding says, in the stats overlay's terms.
/// The Dolby Vision configuration box in it is the proof that Apple's player got Dolby Vision.
struct TrackFormat: Hashable, Sendable {
    var codec: String?
    var range: DynamicRange?
    var colorSpace: PlayerStats.ColorSpace?

    init(_ description: CMFormatDescription) {
        let fourCC = CMFormatDescriptionGetMediaSubType(description)
        codec = Self.codecs[fourCC]
        let extensions = CMFormatDescriptionGetExtensions(description) as? [String: Any] ?? [:]
        let atoms = extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any] ?? [:]
        let transfer = extensions[kCMFormatDescriptionExtension_TransferFunction as String] as? String
        let primaries = extensions[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String
        if let transfer, let primaries {
            colorSpace = .init(primaries: Self.primaries[primaries] ?? primaries, transfer: Self.transfers[transfer] ?? transfer)
        }
        guard CMFormatDescriptionGetMediaType(description) == kCMMediaType_Video else { return }
        if let config = ["dvcC", "dvvC", "dvwC"].lazy.compactMap({ atoms[$0] as? Data }).first, config.count >= 5 {
            let bytes = [UInt8](config)
            range = .dolbyVision(profile: Int(bytes[2] >> 1), compatibleWith: Self.fallbacks[bytes[4] >> 4] ?? nil)
        } else {
            range = switch transfer.flatMap({ Self.transfers[$0] }) {
            case "pq": .hdr10
            case "hlg": .hlg
            default: .sdr
            }
        }
    }

    /// Codec types (CoreMedia names AAC `aac `, not its `mp4a` sample entry), named as the servers name codecs.
    private static let codecs: [FourCharCode: String] = [
        "hvc1": "hevc", "hev1": "hevc", "dvh1": "hevc", "dvhe": "hevc", "avc1": "h264", "avc3": "h264", "av01": "av1",
        "ec-3": "eac3", "ac-3": "ac3", "aac ": "aac", "mp4a": "aac", "flac": "flac", "fLaC": "flac", "alac": "alac", "opus": "opus",
    ].reduce(into: [:]) { codes, entry in codes[FourCharCode(entry.key)] = entry.value }

    /// The base layer a Dolby Vision compatibility id names: 1 HDR10, 2 SDR, 4 HLG, 6 HDR10 (profile 7).
    private static let fallbacks: [UInt8: DynamicRange.Fallback?] = [0: nil, 1: .hdr10, 2: .sdr, 4: .hlg, 6: .hdr10]

    private static let primaries: [String: String] = [
        kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String: "bt.2020",
        kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String: "bt.709",
        kCMFormatDescriptionColorPrimaries_P3_D65 as String: "display-p3",
    ]

    private static let transfers: [String: String] = [
        kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String: "pq",
        kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String: "hlg",
        kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String: "bt.1886",
    ]
}

private extension FourCharCode {
    init(_ code: String) {
        self = code.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
