import CoreMedia
import ZenCore

/// The display mode to ask the TV for while a video plays (frame-rate and dynamic-range matching).
public struct DisplayCriteria: Hashable, Sendable {
    public enum Transfer: Hashable, Sendable { case sdr, pq, hlg }

    public var refreshRate: Float
    public var transfer: Transfer
    public var width: Int
    public var height: Int
    public var codec: CMVideoCodecType

    /// The mode mpv's output needs for `video`, or nil when the frame rate is unknown.
    /// mpv applies the Dolby Vision RPU itself and outputs PQ, so every Dolby Vision
    /// profile asks for an HDR10 mode.
    public init?(for video: VideoTrack) {
        guard let fps = video.frameRate, fps > 0 else { return nil }
        refreshRate = Float(fps)
        switch video.range {
        case .sdr: transfer = .sdr
        case .hdr10, .hdr10Plus, .dolbyVision: transfer = .pq
        case .hlg: transfer = .hlg
        }
        width = video.width
        height = video.height
        codec = switch video.codec.lowercased() {
        case "h264", "avc", "avc1": kCMVideoCodecType_H264
        case "av1": kCMVideoCodecType_AV1
        case "vp9": kCMVideoCodecType_VP9
        case "mpeg2video": kCMVideoCodecType_MPEG2Video
        default: kCMVideoCodecType_HEVC
        }
    }

    /// The format description `AVDisplayCriteria(refreshRate:formatDescription:)` takes.
    public func formatDescription() -> CMVideoFormatDescription? {
        let (primaries, transferFunction, matrix): (CFString, CFString, CFString) = switch transfer {
        case .sdr: (kCMFormatDescriptionColorPrimaries_ITU_R_709_2, kCMFormatDescriptionTransferFunction_ITU_R_709_2, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2)
        case .pq: (kCMFormatDescriptionColorPrimaries_ITU_R_2020, kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ, kCMFormatDescriptionYCbCrMatrix_ITU_R_2020)
        case .hlg: (kCMFormatDescriptionColorPrimaries_ITU_R_2020, kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG, kCMFormatDescriptionYCbCrMatrix_ITU_R_2020)
        }
        let extensions: [CFString: CFString] = [
            kCMFormatDescriptionExtension_ColorPrimaries: primaries,
            kCMFormatDescriptionExtension_TransferFunction: transferFunction,
            kCMFormatDescriptionExtension_YCbCrMatrix: matrix,
        ]
        var description: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, codecType: codec, width: Int32(width), height: Int32(height),
            extensions: extensions as CFDictionary, formatDescriptionOut: &description
        )
        return status == noErr ? description : nil
    }
}
