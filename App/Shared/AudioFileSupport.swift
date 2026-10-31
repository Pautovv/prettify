import Foundation
import AudioToolbox
import AVFAudio

enum AudioFileSupport {
    static let extensions = ["flac", "mp3", "m4a", "aac", "wav", "aif", "aiff", "caf"]

    static func supports(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    static func contentType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "flac": return "audio/flac"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "aac": return "audio/aac"
        case "wav": return "audio/wav"
        case "aif", "aiff": return "audio/aiff"
        case "caf": return "audio/x-caf"
        default: return "application/octet-stream"
        }
    }

    static func hasValidHeader(_ data: Data, fileExtension: String) -> Bool {
        let bytes = Array(data.prefix(16))
        func marker(_ text: String, at offset: Int = 0) -> Bool {
            let expected = Array(text.utf8)
            guard bytes.count >= offset + expected.count else { return false }
            return Array(bytes[offset..<(offset + expected.count)]) == expected
        }
        switch fileExtension.lowercased() {
        case "flac": return marker("fLaC")
        case "mp3":
            if marker("ID3") { return true }
            guard bytes.count >= 3 else { return false }
            return bytes[0] == 0xff && bytes[1] & 0xe0 == 0xe0
                && bytes[1] & 0x06 != 0 && bytes[2] & 0x0c != 0x0c
        case "m4a": return marker("ftyp", at: 4)
        case "aac":
            return marker("ADIF") || (bytes.count >= 2 && bytes[0] == 0xff && bytes[1] & 0xf6 == 0xf0)
        case "wav": return (marker("RIFF") || marker("RF64")) && marker("WAVE", at: 8)
        case "aif", "aiff": return marker("FORM") && (marker("AIFF", at: 8) || marker("AIFC", at: 8))
        case "caf": return marker("caff")
        default: return false
        }
    }

    static func isValidFile(at url: URL, fileExtension: String? = nil, expectedSize: Int64? = nil) -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 4, expectedSize.map({ Int64(size) == $0 }) ?? true,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 16) else { return false }
        return hasValidHeader(header, fileExtension: fileExtension ?? url.pathExtension)
    }
}

enum AudioMetadataReader {
    // Keep the existing metadata representation so FLAC cache records and edits
    // remain compatible. Other formats are decoded by Apple's native readers.
    static func read(from url: URL, includeArtworkData: Bool = false) throws -> FLACMetadata {
        if url.pathExtension.lowercased() == "flac" {
            return try FLACMetadataReader.read(from: url, includeArtworkData: includeArtworkData)
        }
        let audio = try AVAudioFile(forReading: url)
        var metadata = FLACMetadata()
        metadata.sampleRate = Int(audio.processingFormat.sampleRate)
        metadata.channels = Int(audio.processingFormat.channelCount)
        metadata.bitDepth = Int(audio.fileFormat.streamDescription.pointee.mBitsPerChannel)
        metadata.totalSamples = UInt64(max(audio.length, 0))

        var identifier: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &identifier) == noErr,
              let identifier else { return metadata }
        defer { AudioFileClose(identifier) }

        var info: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout.size(ofValue: info))
        if AudioFileGetProperty(identifier, kAudioFilePropertyInfoDictionary, &size, &info) == noErr,
           let values = info?.takeRetainedValue() as? [String: Any] {
            let keys = [
                "title": "title", "artist": "artist", "album": "album",
                "albumartist": "albumartist", "genre": "genre", "year": "date",
                "recordeddate": "date", "tracknumber": "tracknumber",
                "discnumber": "discnumber", "copyright": "copyright", "isrc": "isrc",
                "lyrics": "lyrics", "unsynchronizedlyrics": "lyrics"
            ]
            for (key, value) in values {
                let normalized = key.lowercased().filter { $0.isLetter || $0.isNumber }
                guard let tag = keys[normalized] else { continue }
                let strings: [String]
                if let value = value as? String { strings = [value] }
                else if let value = value as? [String] { strings = value }
                else if let value = value as? NSNumber { strings = [value.stringValue] }
                else { continue }
                metadata.tags[tag, default: []].append(contentsOf: strings.filter { !$0.isEmpty })
            }
        }

        var artwork: Unmanaged<CFData>?
        size = UInt32(MemoryLayout.size(ofValue: artwork))
        if AudioFileGetProperty(identifier, kAudioFilePropertyAlbumArtwork, &size, &artwork) == noErr,
           let data = artwork?.takeRetainedValue() as Data?, !data.isEmpty {
            metadata.hasArtwork = true
            if includeArtworkData { metadata.artworkData = data }
        }
        return metadata
    }
}
