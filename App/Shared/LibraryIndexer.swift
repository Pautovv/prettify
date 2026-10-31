import Foundation

struct IndexingIssue: Codable, Identifiable, Hashable, Sendable {
    var id: String { path + message }
    let path: String
    let message: String
}

struct IndexedLibrary: Sendable {
    let catalog: MusicCatalog
    let fileByTrackID: [String: URL]
    let issues: [IndexingIssue]
    let customAlbumArtwork: [String: Data]
    let customArtistArtwork: [String: Data]
    let customLyrics: [String: LyricsPayload]
    var customArtistAboutArtwork: [String: Data] = [:]

    static let empty = IndexedLibrary(
        catalog: .empty,
        fileByTrackID: [:],
        issues: [],
        customAlbumArtwork: [:],
        customArtistArtwork: [:],
        customLyrics: [:]
    )

    func fileURL(for trackID: String) -> URL? {
        fileByTrackID[trackID]
    }

    func artwork(for albumID: String) -> Data? {
        if let custom = customAlbumArtwork[albumID] { return custom }
        guard let album = catalog.album(id: albumID),
              let trackID = album.artworkTrackID,
              let url = fileByTrackID[trackID] else { return nil }
        return try? AudioMetadataReader.read(from: url, includeArtworkData: true).artworkData
    }

    func artistArtwork(for artistID: String) -> Data? {
        customArtistArtwork[artistID]
    }

    func artistAboutArtwork(for artistID: String) -> Data? {
        customArtistAboutArtwork[artistID]
    }

    func lyrics(for trackID: String) -> LyricsPayload {
        if let custom = customLyrics[trackID] { return custom }
        guard let url = fileByTrackID[trackID],
              let metadata = try? AudioMetadataReader.read(from: url) else {
            return LyricsPayload(plain: nil, synced: [])
        }
        return LyricsPayload(
            plain: metadata.lyrics,
            synced: SyncedLyricsParser.parse(metadata.syncedLyrics)
        )
    }
}

enum LibraryIndexer {
    static func scan(root: URL) throws -> IndexedLibrary {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return .empty
        }

        var drafts: [TrackDraft] = []
        var issues: [IndexingIssue] = []
        var metadataCache = LibraryMetadataCache.load(for: root)
        var liveCacheRecords: [String: LibraryMetadataCache.Record] = [:]

        while let url = enumerator.nextObject() as? URL {
            guard AudioFileSupport.supports(url) else { continue }
            do {
                let values = try url.resourceValues(forKeys: Set(keys))
                let size = Int64(values.fileSize ?? 0)
                let modifiedAt = values.contentModificationDate?.timeIntervalSince1970 ?? 0
                let path = url.standardizedFileURL.path
                let metadata: FLACMetadata
                if let cached = metadataCache.records[path], cached.fileSize == size, cached.modifiedAt == modifiedAt {
                    metadata = cached.metadata
                } else {
                    metadata = try AudioMetadataReader.read(from: url)
                }
                liveCacheRecords[path] = LibraryMetadataCache.Record(
                    fileSize: size,
                    modifiedAt: modifiedAt,
                    metadata: metadata
                )
                drafts.append(makeDraft(url: url, metadata: metadata, fileSize: size, modifiedAt: modifiedAt, root: root))
            } catch {
                issues.append(IndexingIssue(path: url.path, message: error.localizedDescription))
            }
        }
        metadataCache.records = liveCacheRecords
        metadataCache.save(for: root)

        drafts.sort {
            let lhs = ($0.albumArtist.prettifyNormalized, $0.albumTitle.prettifyNormalized, $0.discNumber, $0.trackNumber, $0.title.prettifyNormalized)
            let rhs = ($1.albumArtist.prettifyNormalized, $1.albumTitle.prettifyNormalized, $1.discNumber, $1.trackNumber, $1.title.prettifyNormalized)
            return lhs < rhs
        }

        var artistsByID: [String: MusicArtist] = [:]
        var albumsByID: [String: MusicAlbum] = [:]
        var tracks: [MusicTrack] = []
        var files: [String: URL] = [:]
        let draftsByAlbum = Dictionary(grouping: drafts) { albumID(for: $0) }
        let artistNamesByAlbumID = draftsByAlbum.mapValues { albumDrafts in
            resolveAlbumArtistCredits(
                albumArtist: albumDrafts[0].albumArtist,
                trackArtists: albumDrafts.flatMap(\.artists)
            )
        }

        for draft in drafts {
            let albumID = albumID(for: draft)
            let albumArtistNames = artistNamesByAlbumID[albumID] ?? [draft.albumArtist]
            let artistIDs = albumArtistNames.map { StableID.make("artist", $0) }
            guard let artistID = artistIDs.first else { continue }
            let trackID = StableID.make(
                "track",
                draft.externalID ?? "",
                draft.albumArtist,
                draft.sourceAlbumTitle,
                String(draft.discNumber),
                String(draft.trackNumber),
                draft.title,
                draft.url.standardizedFileURL.path
            )

            let track = MusicTrack(
                id: trackID,
                title: draft.title,
                artistNames: draft.artists,
                albumID: albumID,
                albumTitle: draft.albumTitle,
                albumArtist: draft.albumArtist,
                year: draft.year,
                genre: draft.genre,
                trackNumber: draft.trackNumber,
                discNumber: draft.discNumber,
                duration: draft.duration,
                fileExtension: draft.url.pathExtension.lowercased(),
                hasArtwork: draft.hasArtwork,
                hasLyrics: draft.hasLyrics,
                hasSyncedLyrics: draft.hasSyncedLyrics,
                fileSize: draft.fileSize,
                audioRevision: draft.audioRevision
            )
            tracks.append(track)
            files[trackID] = draft.url

            for (id, name) in zip(artistIDs, albumArtistNames) {
                var artist = artistsByID[id] ?? MusicArtist(
                    id: id,
                    name: name,
                    sortName: name,
                    albumIDs: []
                )
                if !artist.albumIDs.contains(albumID) { artist.albumIDs.append(albumID) }
                artistsByID[id] = artist
            }

            var album = albumsByID[albumID] ?? MusicAlbum(
                id: albumID,
                title: draft.albumTitle,
                artistID: artistID,
                artistName: albumArtistNames.joined(separator: ", "),
                additionalArtistIDs: artistIDs.count > 1 ? Array(artistIDs.dropFirst()) : nil,
                releaseType: draft.releaseType,
                year: draft.year,
                genre: draft.genre,
                artworkTrackID: draft.hasArtwork ? trackID : nil,
                trackIDs: [],
                copyrightNotice: draft.copyrightNotice,
                recordingNotice: draft.recordingNotice
            )
            album.trackIDs.append(trackID)
            if album.artworkTrackID == nil, draft.hasArtwork { album.artworkTrackID = trackID }
            if album.copyrightNotice == nil { album.copyrightNotice = draft.copyrightNotice }
            if album.recordingNotice == nil { album.recordingNotice = draft.recordingNotice }
            albumsByID[albumID] = album
        }

        let trackMap = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        var albums = albumsByID.values.map { album -> MusicAlbum in
            var result = album
            result.trackIDs.sort {
                guard let lhs = trackMap[$0], let rhs = trackMap[$1] else { return $0 < $1 }
                return (lhs.discNumber, lhs.trackNumber, lhs.title) < (rhs.discNumber, rhs.trackNumber, rhs.title)
            }
            return result
        }
        albums.sort {
            if $0.artistName != $1.artistName { return $0.artistName.localizedStandardCompare($1.artistName) == .orderedAscending }
            if $0.year != $1.year { return ($0.year ?? 0) > ($1.year ?? 0) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }

        let albumMap = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0) })
        var artists = artistsByID.values.map { artist -> MusicArtist in
            var result = artist
            result.albumIDs.sort {
                guard let lhs = albumMap[$0], let rhs = albumMap[$1] else { return $0 < $1 }
                if lhs.year != rhs.year { return (lhs.year ?? 0) > (rhs.year ?? 0) }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            return result
        }
        artists.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        let catalog = MusicCatalog(
            revision: Int64(Date().timeIntervalSince1970 * 1_000),
            generatedAt: .now,
            artists: artists,
            albums: albums,
            tracks: tracks
        )
        return IndexedLibrary(
            catalog: catalog,
            fileByTrackID: files,
            issues: issues,
            customAlbumArtwork: [:],
            customArtistArtwork: [:],
            customLyrics: [:]
        )
    }

    private static func makeDraft(url: URL, metadata: FLACMetadata, fileSize: Int64, modifiedAt: TimeInterval, root: URL) -> TrackDraft {
        let title = metadata.title ?? url.deletingPathExtension().lastPathComponent
        let parent = url.deletingLastPathComponent()
        let grandparent = parent.deletingLastPathComponent()
        let isLooseSingle = grandparent.standardizedFileURL == root.standardizedFileURL
        let fallbackArtist = isLooseSingle ? parent.lastPathComponent : grandparent.lastPathComponent
        let albumArtist = metadata.albumArtist ?? fallbackArtist
        let artists = cleanedArtistValues(metadata.artists.isEmpty ? [albumArtist] : metadata.artists)
        let fallbackAlbum = parent.lastPathComponent == albumArtist ? "Singles" : parent.lastPathComponent
        let sourceAlbumTitle = metadata.album ?? fallbackAlbum
        let releaseTitle = releaseTitle(
            trackTitle: title,
            taggedAlbumTitle: sourceAlbumTitle,
            isLooseSingle: isLooseSingle
        )

        return TrackDraft(
            url: url,
            title: title,
            artists: artists,
            albumArtist: albumArtist,
            albumTitle: releaseTitle,
            sourceAlbumTitle: sourceAlbumTitle,
            releaseType: isLooseSingle ? .single : .album,
            year: metadata.year,
            genre: metadata.genre,
            copyrightNotice: metadata.copyrightNotice,
            recordingNotice: metadata.recordingNotice,
            trackNumber: max(metadata.trackNumber, 1),
            discNumber: max(metadata.discNumber, 1),
            duration: metadata.duration,
            hasArtwork: metadata.hasArtwork,
            hasLyrics: metadata.lyrics != nil,
            hasSyncedLyrics: metadata.syncedLyrics != nil,
            externalID: metadata.isrc ?? metadata.spotifyID,
            fileSize: fileSize,
            audioRevision: Int64(modifiedAt * 1_000_000)
        )
    }

    static func releaseTitle(trackTitle: String, taggedAlbumTitle: String, isLooseSingle: Bool) -> String {
        isLooseSingle ? trackTitle : taggedAlbumTitle
    }

    private static func albumID(for draft: TrackDraft) -> String {
        if draft.releaseType == .single {
            return StableID.make(
                "single",
                draft.albumArtist,
                draft.albumTitle,
                draft.externalID ?? draft.url.standardizedFileURL.path
            )
        }
        return StableID.make(
            "album",
            draft.albumArtist,
            draft.albumTitle,
            draft.year.map(String.init) ?? ""
        )
    }

    static func splitArtistCredits(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values
            .flatMap { value in
                value.split(separator: ",", omittingEmptySubsequences: true)
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            .filter { value in
                guard !value.isEmpty else { return false }
                return seen.insert(value.prettifyNormalized).inserted
            }
    }

    static func resolveAlbumArtistCredits(albumArtist: String, trackArtists: [String]) -> [String] {
        let components = splitArtistCredits([albumArtist])
        guard components.count > 1 else { return [albumArtist] }
        let knownTrackArtists = Set(cleanedArtistValues(trackArtists).map(\.prettifyNormalized))
        guard components.allSatisfy({ knownTrackArtists.contains($0.prettifyNormalized) }) else {
            return [albumArtist]
        }
        return components
    }

    private static func cleanedArtistValues(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { value in
                guard !value.isEmpty else { return false }
                return seen.insert(value.prettifyNormalized).inserted
            }
    }
}

private struct TrackDraft {
    let url: URL
    let title: String
    let artists: [String]
    let albumArtist: String
    let albumTitle: String
    let sourceAlbumTitle: String
    let releaseType: MusicReleaseType
    let year: Int?
    let genre: String?
    let copyrightNotice: String?
    let recordingNotice: String?
    let trackNumber: Int
    let discNumber: Int
    let duration: TimeInterval
    let hasArtwork: Bool
    let hasLyrics: Bool
    let hasSyncedLyrics: Bool
    let externalID: String?
    let fileSize: Int64
    let audioRevision: Int64
}

private struct LibraryMetadataCache: Codable {
    struct Record: Codable {
        let fileSize: Int64
        let modifiedAt: TimeInterval
        let metadata: FLACMetadata
    }

    var records: [String: Record] = [:]

    static func load(for root: URL) -> LibraryMetadataCache {
        guard let data = try? Data(contentsOf: fileURL(for: root)),
              let value = try? JSONDecoder.prettify.decode(LibraryMetadataCache.self, from: data) else {
            return LibraryMetadataCache()
        }
        return value
    }

    func save(for root: URL) {
        guard let data = try? JSONEncoder.prettify.encode(self) else { return }
        try? data.write(to: Self.fileURL(for: root), options: .atomic)
    }

    private static func fileURL(for root: URL) -> URL {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("prettify-index", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(StableID.make("library-cache", root.standardizedFileURL.path)).json")
    }
}
