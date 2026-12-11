import Foundation
import ZenCore

/// Compact, allocation-lean binary codec for `MediaItem` rows in `LibraryStore`.
/// Encodes every field except `userData` (which lives directly in SQLite columns so
/// fingerprint sweeps and watched-state updates never touch the blob).
enum MediaItemCodec {
    private static let magic: UInt8 = 0x5A // 'Z'
    private static let formatVersion: UInt8 = 1

    enum CodecError: Error {
        case truncated
        case invalidFormat
    }

    /// Reusable encoder buffer; one instance encodes an entire batch without per-row allocations.
    struct Encoder {
        private var bytes: [UInt8] = []

        init(capacity: Int = 1024) {
            bytes.reserveCapacity(capacity)
        }

        mutating func encode(_ item: MediaItem) -> Data {
            bytes.removeAll(keepingCapacity: true)
            bytes.append(magic)
            bytes.append(formatVersion)
            bytes.append(Self.kindByte(item.kind))

            // Presence bitmask for optional fields (16 bits).
            var flags: UInt16 = 0
            if item.library != nil { flags |= 1 << 0 }
            if item.overview != nil { flags |= 1 << 1 }
            if item.year != nil { flags |= 1 << 2 }
            if item.premiereDate != nil { flags |= 1 << 3 }
            if item.runtime != nil { flags |= 1 << 4 }
            if item.officialRating != nil { flags |= 1 << 5 }
            if item.communityRating != nil { flags |= 1 << 6 }
            if item.criticRating != nil { flags |= 1 << 7 }
            if item.dateAdded != nil { flags |= 1 << 8 }
            if item.etag != nil { flags |= 1 << 9 }
            if !item.genres.isEmpty { flags |= 1 << 10 }
            if !item.providerIDs.isEmpty { flags |= 1 << 11 }
            if !item.images.tags.isEmpty { flags |= 1 << 12 }
            if !item.images.parentTags.isEmpty { flags |= 1 << 13 }
            writeUInt16(flags)

            writeString(item.id.rawValue)
            if let library = item.library { writeString(library.rawValue) }

            switch item.placement {
            case .standalone:
                bytes.append(0)
            case .season(let seriesID, let number):
                bytes.append(1)
                writeString(seriesID.rawValue)
                writeOptionalInt(number)
            case .episode(let ep):
                bytes.append(2)
                writeString(ep.seriesID.rawValue)
                writeString(ep.seriesName)
                writeOptionalString(ep.seasonID?.rawValue)
                writeOptionalInt(ep.season)
                writeOptionalInt(ep.number)
            }

            writeString(item.name)
            writeString(item.sortName)
            if let overview = item.overview { writeString(overview) }
            if let year = item.year { writeInt64(Int64(year)) }
            if let premiereDate = item.premiereDate { writeDouble(premiereDate.timeIntervalSinceReferenceDate) }
            if let runtime = item.runtime { writeDouble(runtime) }
            if let officialRating = item.officialRating { writeString(officialRating) }
            if let communityRating = item.communityRating { writeDouble(communityRating) }
            if let criticRating = item.criticRating { writeDouble(criticRating) }
            if let dateAdded = item.dateAdded { writeDouble(dateAdded.timeIntervalSinceReferenceDate) }
            if let etag = item.etag { writeString(etag) }

            if !item.genres.isEmpty {
                writeVarInt(item.genres.count)
                for genre in item.genres { writeString(genre) }
            }
            if !item.providerIDs.isEmpty {
                writeVarInt(item.providerIDs.count)
                for (k, v) in item.providerIDs {
                    writeString(k)
                    writeString(v)
                }
            }
            if !item.images.tags.isEmpty {
                writeVarInt(item.images.tags.count)
                for (k, v) in item.images.tags {
                    bytes.append(Self.imageKindByte(k))
                    writeString(v)
                }
            }
            if !item.images.parentTags.isEmpty {
                writeVarInt(item.images.parentTags.count)
                for (k, ref) in item.images.parentTags {
                    bytes.append(Self.imageKindByte(k))
                    writeString(ref.item.rawValue)
                    bytes.append(Self.imageKindByte(ref.kind))
                    writeString(ref.tag)
                }
            }

            return Data(bytes)
        }

        @inline(__always)
        private mutating func writeVarInt(_ value: Int) {
            var v = UInt64(bitPattern: Int64(value))
            while v >= 0x80 {
                bytes.append(UInt8(v & 0x7F) | 0x80)
                v >>= 7
            }
            bytes.append(UInt8(v))
        }

        @inline(__always)
        private mutating func writeUInt16(_ value: UInt16) {
            bytes.append(UInt8(truncatingIfNeeded: value))
            bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        }

        @inline(__always)
        private mutating func writeInt64(_ value: Int64) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
        }

        @inline(__always)
        private mutating func writeDouble(_ value: Double) {
            var le = value.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
        }

        @inline(__always)
        private mutating func writeString(_ string: String) {
            let utf8 = string.utf8
            writeVarInt(utf8.count)
            bytes.append(contentsOf: utf8)
        }

        @inline(__always)
        private mutating func writeOptionalString(_ string: String?) {
            if let string {
                bytes.append(1)
                writeString(string)
            } else {
                bytes.append(0)
            }
        }

        @inline(__always)
        private mutating func writeOptionalInt(_ value: Int?) {
            if let value {
                bytes.append(1)
                writeInt64(Int64(value))
            } else {
                bytes.append(0)
            }
        }

        @inline(__always)
        private static func kindByte(_ kind: ItemKind) -> UInt8 {
            switch kind {
            case .movie: 0
            case .series: 1
            case .season: 2
            case .episode: 3
            }
        }

        @inline(__always)
        private static func imageKindByte(_ kind: ImageKind) -> UInt8 {
            switch kind {
            case .primary: 0
            case .backdrop: 1
            case .thumb: 2
            case .logo: 3
            }
        }
    }

    static func decode(_ data: Data, userData: UserData) throws -> MediaItem {
        try data.withUnsafeBytes { raw in
            var reader = Reader(raw)
            guard try reader.readByte() == magic, try reader.readByte() == formatVersion else {
                throw CodecError.invalidFormat
            }
            let kind = try reader.readKind()
            let flags = try reader.readUInt16()

            let id = ItemID(rawValue: try reader.readString())
            let library = (flags & (1 << 0) != 0) ? ItemID(rawValue: try reader.readString()) : nil

            let placement: Placement
            switch try reader.readByte() {
            case 0:
                placement = .standalone
            case 1:
                let seriesID = ItemID(rawValue: try reader.readString())
                let number = try reader.readOptionalInt()
                placement = .season(seriesID: seriesID, number: number)
            case 2:
                let seriesID = ItemID(rawValue: try reader.readString())
                let seriesName = try reader.readString()
                let seasonID = try reader.readOptionalString().map(ItemID.init(rawValue:))
                let season = try reader.readOptionalInt()
                let number = try reader.readOptionalInt()
                placement = .episode(.init(seriesID: seriesID, seriesName: seriesName, seasonID: seasonID, season: season, number: number))
            default:
                throw CodecError.invalidFormat
            }

            let name = try reader.readString()
            let sortName = try reader.readString()
            let overview = (flags & (1 << 1) != 0) ? try reader.readString() : nil
            let year = (flags & (1 << 2) != 0) ? Int(try reader.readInt64()) : nil
            let premiereDate = (flags & (1 << 3) != 0) ? Date(timeIntervalSinceReferenceDate: try reader.readDouble()) : nil
            let runtime = (flags & (1 << 4) != 0) ? try reader.readDouble() : nil
            let officialRating = (flags & (1 << 5) != 0) ? try reader.readString() : nil
            let communityRating = (flags & (1 << 6) != 0) ? try reader.readDouble() : nil
            let criticRating = (flags & (1 << 7) != 0) ? try reader.readDouble() : nil
            let dateAdded = (flags & (1 << 8) != 0) ? Date(timeIntervalSinceReferenceDate: try reader.readDouble()) : nil
            let etag = (flags & (1 << 9) != 0) ? try reader.readString() : nil

            var genres: [String] = []
            if flags & (1 << 10) != 0 {
                let count = try reader.readVarInt()
                genres.reserveCapacity(count)
                for _ in 0..<count { genres.append(try reader.readString()) }
            }

            var providerIDs: [String: String] = [:]
            if flags & (1 << 11) != 0 {
                let count = try reader.readVarInt()
                providerIDs.reserveCapacity(count)
                for _ in 0..<count {
                    let k = try reader.readString()
                    let v = try reader.readString()
                    providerIDs[k] = v
                }
            }

            var tags: [ImageKind: String] = [:]
            if flags & (1 << 12) != 0 {
                let count = try reader.readVarInt()
                tags.reserveCapacity(count)
                for _ in 0..<count {
                    let k = try reader.readImageKind()
                    tags[k] = try reader.readString()
                }
            }

            var parentTags: [ImageKind: ImageRef] = [:]
            if flags & (1 << 13) != 0 {
                let count = try reader.readVarInt()
                parentTags.reserveCapacity(count)
                for _ in 0..<count {
                    let k = try reader.readImageKind()
                    let refItem = ItemID(rawValue: try reader.readString())
                    let refKind = try reader.readImageKind()
                    let refTag = try reader.readString()
                    parentTags[k] = ImageRef(item: refItem, kind: refKind, tag: refTag)
                }
            }

            return MediaItem(
                id: id, kind: kind, library: library, placement: placement,
                name: name, sortName: sortName, overview: overview, year: year,
                premiereDate: premiereDate, runtime: runtime, officialRating: officialRating,
                communityRating: communityRating, criticRating: criticRating, genres: genres,
                providerIDs: providerIDs, images: ImageTags(tags: tags, parentTags: parentTags),
                dateAdded: dateAdded, etag: etag, userData: userData
            )
        }
    }

    private struct Reader {
        let buffer: UnsafeRawBufferPointer
        var offset: Int = 0

        init(_ buffer: UnsafeRawBufferPointer) {
            self.buffer = buffer
        }

        @inline(__always)
        mutating func readByte() throws -> UInt8 {
            guard offset < buffer.count else { throw CodecError.truncated }
            let b = buffer[offset]
            offset += 1
            return b
        }

        @inline(__always)
        mutating func readUInt16() throws -> UInt16 {
            guard offset + 2 <= buffer.count else { throw CodecError.truncated }
            let lo = UInt16(buffer[offset])
            let hi = UInt16(buffer[offset + 1]) << 8
            offset += 2
            return lo | hi
        }

        @inline(__always)
        mutating func readInt64() throws -> Int64 {
            guard offset + 8 <= buffer.count else { throw CodecError.truncated }
            let raw = buffer.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            offset += 8
            return Int64(bitPattern: UInt64(littleEndian: raw))
        }

        @inline(__always)
        mutating func readDouble() throws -> Double {
            guard offset + 8 <= buffer.count else { throw CodecError.truncated }
            let raw = buffer.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            offset += 8
            return Double(bitPattern: UInt64(littleEndian: raw))
        }

        @inline(__always)
        mutating func readVarInt() throws -> Int {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                let b = try readByte()
                result |= UInt64(b & 0x7F) << shift
                if b & 0x80 == 0 { return Int(result) }
                shift += 7
                if shift >= 64 { throw CodecError.invalidFormat }
            }
        }

        @inline(__always)
        mutating func readString() throws -> String {
            let count = try readVarInt()
            guard count >= 0, offset + count <= buffer.count else { throw CodecError.truncated }
            if count == 0 { return "" }
            let slice = UnsafeRawBufferPointer(rebasing: buffer[offset..<(offset + count)])
            offset += count
            return String(decoding: slice, as: UTF8.self)
        }

        @inline(__always)
        mutating func readOptionalString() throws -> String? {
            try readByte() == 0 ? nil : try readString()
        }

        @inline(__always)
        mutating func readOptionalInt() throws -> Int? {
            try readByte() == 0 ? nil : Int(try readInt64())
        }

        @inline(__always)
        mutating func readKind() throws -> ItemKind {
            switch try readByte() {
            case 0: .movie
            case 1: .series
            case 2: .season
            case 3: .episode
            default: throw CodecError.invalidFormat
            }
        }

        @inline(__always)
        mutating func readImageKind() throws -> ImageKind {
            switch try readByte() {
            case 0: .primary
            case 1: .backdrop
            case 2: .thumb
            case 3: .logo
            default: throw CodecError.invalidFormat
            }
        }
    }
}
