import Foundation

struct FLACMetadata: Codable, Sendable {
    var tags: [String: [String]] = [:]
    var sampleRate: Int = 0
    var channels: Int = 0
    var bitDepth: Int = 0
    var totalSamples: UInt64 = 0
    var hasArtwork = false
    var artworkMIME: String?
    var artworkData: Data?

    var duration: TimeInterval {
        sampleRate > 0 ? TimeInterval(totalSamples) / TimeInterval(sampleRate) : 0
    }

    func values(_ key: String) -> [String] {
        tags[key.lowercased()] ?? []
    }

    func first(_ key: String) -> String? {
        values(key).first?.prettifyNilIfEmpty
    }

    var title: String? { first("title") }
    var artists: [String] { values("artist").filter { !$0.isEmpty } }
    var albumArtist: String? { first("albumartist") ?? artists.first }
    var album: String? { first("album") }
    var date: String? { first("date") ?? first("year") }
    var genre: String? { first("genre") }
    var copyrightNotice: String? { first("copyright") }
    var recordingNotice: String? {
        first("phonographiccopyright") ?? first("phonographic copyright") ?? first("recordingcopyright")
    }
    var isrc: String? { first("isrc") }
    var spotifyID: String? { first("spotify_id") }
    var lyrics: String? { first("lyrics") }
    var syncedLyrics: String? { first("syncedlyrics") }

    var year: Int? {
        guard let date else { return nil }
        return Int(date.prefix(4))
    }

    var trackNumber: Int {
        Self.leadingNumber(first("tracknumber")) ?? 0
    }

    var discNumber: Int {
        Self.leadingNumber(first("discnumber")) ?? 1
    }

    private static func leadingNumber(_ source: String?) -> Int? {
        guard let source else { return nil }
        return Int(source.split(separator: "/", maxSplits: 1).first ?? "")
    }
}

enum FLACReaderError: LocalizedError {
    case invalidFile
    case truncatedMetadata

    var errorDescription: String? {
        switch self {
        case .invalidFile: return "The file is not a valid FLAC."
        case .truncatedMetadata: return "The FLAC metadata is damaged or incomplete."
        }
    }
}

enum FLACMetadataReader {
    static func read(from url: URL, includeArtworkData: Bool = false) throws -> FLACMetadata {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        guard try handle.read(upToCount: 4) == Data("fLaC".utf8) else {
            throw FLACReaderError.invalidFile
        }

        var metadata = FLACMetadata()
        var isLastBlock = false

        while !isLastBlock {
            guard let header = try handle.read(upToCount: 4), header.count == 4 else {
                throw FLACReaderError.truncatedMetadata
            }

            isLastBlock = (header[0] & 0x80) != 0
            let type = header[0] & 0x7f
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            guard let block = try handle.read(upToCount: length), block.count == length else {
                throw FLACReaderError.truncatedMetadata
            }

            switch type {
            case 0:
                parseStreamInfo(block, into: &metadata)
            case 4:
                try parseVorbisComments(block, into: &metadata)
            case 6:
                try parsePicture(block, includeData: includeArtworkData, into: &metadata)
            default:
                break
            }
        }

        return metadata
    }

    private static func parseStreamInfo(_ data: Data, into metadata: inout FLACMetadata) {
        guard data.count >= 18 else { return }
        var packed: UInt64 = 0
        for byte in data[10..<18] {
            packed = (packed << 8) | UInt64(byte)
        }
        metadata.sampleRate = Int((packed >> 44) & 0xF_FFFF)
        metadata.channels = Int((packed >> 41) & 0x7) + 1
        metadata.bitDepth = Int((packed >> 36) & 0x1F) + 1
        metadata.totalSamples = packed & 0xF_FFFF_FFFF
    }

    private static func parseVorbisComments(_ data: Data, into metadata: inout FLACMetadata) throws {
        var cursor = BinaryCursor(data: data)
        let vendorLength = Int(try cursor.readUInt32(littleEndian: true))
        try cursor.skip(vendorLength)
        let count = Int(try cursor.readUInt32(littleEndian: true))

        for _ in 0..<count {
            let length = Int(try cursor.readUInt32(littleEndian: true))
            let bytes = try cursor.readData(count: length)
            guard let comment = String(data: bytes, encoding: .utf8),
                  let separator = comment.firstIndex(of: "=") else { continue }
            let key = String(comment[..<separator]).lowercased()
            let value = String(comment[comment.index(after: separator)...])
            metadata.tags[key, default: []].append(value)
        }
    }

    private static func parsePicture(
        _ data: Data,
        includeData: Bool,
        into metadata: inout FLACMetadata
    ) throws {
        var cursor = BinaryCursor(data: data)
        _ = try cursor.readUInt32(littleEndian: false)
        let mimeLength = Int(try cursor.readUInt32(littleEndian: false))
        let mimeData = try cursor.readData(count: mimeLength)
        let descriptionLength = Int(try cursor.readUInt32(littleEndian: false))
        try cursor.skip(descriptionLength)
        try cursor.skip(16) // width, height, depth, indexed colors
        let imageLength = Int(try cursor.readUInt32(littleEndian: false))
        let image = try cursor.readData(count: imageLength)

        metadata.hasArtwork = imageLength > 0
        metadata.artworkMIME = String(data: mimeData, encoding: .utf8)
        if includeData { metadata.artworkData = image }
    }
}

private struct BinaryCursor {
    let data: Data
    var offset = 0

    mutating func skip(_ count: Int) throws {
        guard count >= 0, offset + count <= data.count else {
            throw FLACReaderError.truncatedMetadata
        }
        offset += count
    }

    mutating func readData(count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else {
            throw FLACReaderError.truncatedMetadata
        }
        defer { offset += count }
        return data.subdata(in: offset..<(offset + count))
    }

    mutating func readUInt32(littleEndian: Bool) throws -> UInt32 {
        let bytes = try readData(count: 4)
        if littleEndian {
            return UInt32(bytes[0])
                | UInt32(bytes[1]) << 8
                | UInt32(bytes[2]) << 16
                | UInt32(bytes[3]) << 24
        }
        return UInt32(bytes[0]) << 24
            | UInt32(bytes[1]) << 16
            | UInt32(bytes[2]) << 8
            | UInt32(bytes[3])
    }
}
