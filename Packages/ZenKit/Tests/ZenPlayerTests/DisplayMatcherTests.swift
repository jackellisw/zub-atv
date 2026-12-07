import CoreMedia
import Testing
import ZenCore
@testable import ZenPlayer

@Test func sdrFilmAsksFor23976WithRec709() throws {
    let c = try #require(DisplayCriteria(for: VideoTrack(codec: "h264", width: 1920, height: 1080, frameRate: 23.976)))
    #expect(c.refreshRate == 23.976)
    #expect(c.transfer == .sdr)
    #expect((c.width, c.height) == (1920, 1080))
    #expect(c.codec == kCMVideoCodecType_H264)
}

@Test func hdrRangesMapToTheTransferMPVOutputs() {
    func transfer(_ range: DynamicRange) -> DisplayCriteria.Transfer? {
        DisplayCriteria(for: VideoTrack(codec: "hevc", width: 3840, height: 2160, frameRate: 24, range: range))?.transfer
    }
    #expect(transfer(.hdr10) == .pq)
    #expect(transfer(.hdr10Plus) == .pq)
    #expect(transfer(.hlg) == .hlg)
    #expect(transfer(.dolbyVision(profile: 8, compatibleWith: .hdr10)) == .pq)
    #expect(transfer(.dolbyVision(profile: 8, compatibleWith: .hlg)) == .pq)
    #expect(transfer(.dolbyVision(profile: 5, compatibleWith: nil)) == .pq)
}

@Test func unknownFrameRateAsksForNothing() {
    #expect(DisplayCriteria(for: VideoTrack(codec: "hevc", width: 3840, height: 2160, frameRate: nil, range: .hdr10)) == nil)
    #expect(DisplayCriteria(for: VideoTrack(codec: "hevc", width: 3840, height: 2160, frameRate: 0)) == nil)
}

@Test func formatDescriptionCarriesTheColourTags() throws {
    let c = try #require(DisplayCriteria(for: VideoTrack(codec: "hevc", width: 3840, height: 2160, frameRate: 50, range: .hlg)))
    let fd = try #require(c.formatDescription())
    #expect(CMFormatDescriptionGetMediaSubType(fd) == kCMVideoCodecType_HEVC)
    #expect(CMVideoFormatDescriptionGetDimensions(fd).width == 3840)
    let transfer = CMFormatDescriptionGetExtension(fd, extensionKey: kCMFormatDescriptionExtension_TransferFunction)
    let primaries = CMFormatDescriptionGetExtension(fd, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries)
    #expect(transfer as? String == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
    #expect(primaries as? String == kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String)
}
