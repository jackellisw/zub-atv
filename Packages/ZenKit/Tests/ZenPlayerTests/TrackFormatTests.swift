import CoreMedia
import Foundation
import Testing
import ZenCore
@testable import ZenPlayer

private func video(_ codec: String, transfer: CFString, primaries: CFString, atoms: [String: Data] = [:]) throws -> CMFormatDescription {
    var extensions: [CFString: Any] = [
        kCMFormatDescriptionExtension_TransferFunction: transfer,
        kCMFormatDescriptionExtension_ColorPrimaries: primaries,
    ]
    if !atoms.isEmpty { extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] = atoms }
    var description: CMFormatDescription?
    let type = codec.utf8.reduce(FourCharCode(0)) { $0 << 8 | FourCharCode($1) }
    CMVideoFormatDescriptionCreate(
        allocator: nil, codecType: type, width: 3840, height: 2160, extensions: extensions as CFDictionary, formatDescriptionOut: &description
    )
    return try #require(description)
}

/// The dvvC box Jellyfin's 8.1 remux wrote for the test file: version 1.0, profile 8, level 6,
/// RPU and base layer present, compatibility id 1 (scripts/test-server, `ZEN_DOLBY_VISION=1`).
private let dvvC81 = Data([0x01, 0x00, 0x10, 0x35, 0x10] + [UInt8](repeating: 0, count: 19))
/// Its profile 5 dvcC: profile 5, level 6, compatibility id 0.
private let dvcC5 = Data([0x01, 0x00, 0x0A, 0x35, 0x00] + [UInt8](repeating: 0, count: 19))

@Test func dolbyVisionConfigurationNamesTheProfileAndBaseLayer() throws {
    let p81 = TrackFormat(try video("hvc1", transfer: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
                                    primaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020, atoms: ["dvvC": dvvC81]))
    #expect(p81.codec == "hevc")
    #expect(p81.range == .dolbyVision(profile: 8, compatibleWith: .hdr10))
    #expect(p81.colorSpace == .init(primaries: "bt.2020", transfer: "pq"))

    let p5 = TrackFormat(try video("dvh1", transfer: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
                                   primaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020, atoms: ["dvcC": dvcC5]))
    #expect(p5.codec == "hevc")
    #expect(p5.range == .dolbyVision(profile: 5, compatibleWith: nil))
}

@Test func withoutDolbyVisionTheTransferNamesTheRange() throws {
    let hdr10 = TrackFormat(try video("hvc1", transfer: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
                                      primaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020))
    #expect(hdr10.range == .hdr10, "HDR10 is what a remux that lost its Dolby Vision box shows")
    let sdr = TrackFormat(try video("avc1", transfer: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                                    primaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2))
    #expect(sdr.codec == "h264")
    #expect(sdr.range == .sdr)
    #expect(sdr.colorSpace == .init(primaries: "bt.709", transfer: "bt.1886"))
}

@Test func audioCodecsUseServerNames() throws {
    var description: CMAudioFormatDescription?
    var asbd = AudioStreamBasicDescription(
        mSampleRate: 48000, mFormatID: kAudioFormatEnhancedAC3, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 1536,
        mBytesPerFrame: 0, mChannelsPerFrame: 6, mBitsPerChannel: 0, mReserved: 0
    )
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                   extensions: nil, formatDescriptionOut: &description)
    let format = TrackFormat(try #require(description))
    #expect(format.codec == "eac3")
    #expect(format.range == nil)
}
