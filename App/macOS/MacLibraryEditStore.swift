import Foundation

struct MacLibraryEdits: Codable, Sendable {
    var artists: [String: MusicArtist] = [:]
    var albums: [String: MusicAlbum] = [:]
    var tracks: [String: MusicTrack] = [:]
    var removedArtistIDs: Set<String> = []
    var removedAlbumIDs: Set<String> = []
    var removedTrackIDs: Set<String> = []
    var customTrackPaths: [String: String] = [:]
    var albumArtwork: [String: Data] = [:]
    var artistArtwork: [String: Data] = [:]
    var artistAboutArtwork: [String: Data]? = nil
    var manualTrackAlbumIDs: Set<String>? = nil
    var lyricOverrides: [String: LyricsPayload]? = nil
    var artistRedirects: [String: String]? = nil
    var discoveryStories: [DiscoveryStory]? = nil
}

struct MacLibraryEditStore {
    private let fileURL: URL
    private let backupDirectory: URL

    init(fileManager: FileManager = .default) {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let folder = support.appendingPathComponent("prettify", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("library-edits.json")
        backupDirectory = folder.appendingPathComponent("Edit Backups", isDirectory: true)
        try? fileManager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
    }

    func load() -> MacLibraryEdits {
        guard let data = try? Data(contentsOf: fileURL),
              let edits = try? JSONDecoder.prettify.decode(MacLibraryEdits.self, from: data) else {
            return MacLibraryEdits()
        }
        return edits
    }

    func save(_ edits: MacLibraryEdits) throws {
        let data = try JSONEncoder.prettify.encode(edits)
        let previous: Data
        if let existing = try? Data(contentsOf: fileURL) {
            previous = existing
        } else {
            previous = try JSONEncoder.prettify.encode(MacLibraryEdits())
        }
        if previous != data {
            try previous.write(to: nextBackupURL(), options: .atomic)
            pruneBackups()
        }
        try data.write(to: fileURL, options: .atomic)
    }

    func createBackup() throws {
        let existing: Data
        if let saved = try? Data(contentsOf: fileURL) {
            existing = saved
        } else {
            existing = try JSONEncoder.prettify.encode(MacLibraryEdits())
        }
        try existing.write(to: nextBackupURL(), options: .atomic)
        pruneBackups()
    }

    func restoreLatestBackup() -> MacLibraryEdits? {
        guard let url = backupURLs().first,
              let data = try? Data(contentsOf: url),
              let edits = try? JSONDecoder.prettify.decode(MacLibraryEdits.self, from: data) else { return nil }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.removeItem(at: url)
        return edits
    }

    var backupCount: Int { backupURLs().count }

    private func nextBackupURL() -> URL {
        let stamp = Int64(Date().timeIntervalSince1970 * 1_000)
        return backupDirectory.appendingPathComponent("library-edits-\(stamp)-\(UUID().uuidString).json")
    }

    private func backupURLs() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: backupDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []).sorted {
            let lhs = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rhs = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lhs > rhs
        }
    }

    private func pruneBackups() {
        for url in backupURLs().dropFirst(25) { try? FileManager.default.removeItem(at: url) }
    }
}

extension MacLibraryEdits {
    func rebased(to scanned: IndexedLibrary) -> MacLibraryEdits {
        var result = self
        let scannedTracks = Dictionary(uniqueKeysWithValues: scanned.catalog.tracks.map { ($0.id, $0) })
        let scannedAlbumIDs = Set(scanned.catalog.albums.map(\.id))

        // Folder layout owns release grouping. Preserve editable track metadata, but
        // always move scanned tracks to the release currently inferred from disk.
        result.tracks = result.tracks.filter { id, _ in
            scannedTracks[id] != nil || result.customTrackPaths[id] != nil
        }
        for (id, scannedTrack) in scannedTracks {
            guard var editedTrack = result.tracks[id] else { continue }
            // Source-file properties are not editable metadata; refresh them on every rescan.
            editedTrack.fileSize = scannedTrack.fileSize
            editedTrack.audioRevision = scannedTrack.audioRevision
            editedTrack.fileExtension = scannedTrack.fileExtension
            editedTrack.duration = scannedTrack.duration
            if !(result.manualTrackAlbumIDs ?? []).contains(id) {
                editedTrack.albumID = scannedTrack.albumID
                editedTrack.albumTitle = scannedTrack.albumTitle
                editedTrack.albumArtist = scannedTrack.albumArtist
            }
            result.tracks[id] = editedTrack
        }

        let manuallyAssignedAlbumIDs = Set((result.manualTrackAlbumIDs ?? []).compactMap { result.tracks[$0]?.albumID })
        let customAlbumIDs = Set(result.customTrackPaths.keys.compactMap { result.tracks[$0]?.albumID })
            .union(manuallyAssignedAlbumIDs)
        let emptyCustomAlbumIDs = Set(result.albums.values
            .filter { !scannedAlbumIDs.contains($0.id) && $0.trackIDs.isEmpty }
            .map(\.id))
        let retainedAlbumIDs = scannedAlbumIDs.union(customAlbumIDs).union(emptyCustomAlbumIDs)

        result.albums = result.albums.filter { retainedAlbumIDs.contains($0.key) }
        result.albumArtwork = result.albumArtwork.filter { retainedAlbumIDs.contains($0.key) }
        result.removedAlbumIDs = result.removedAlbumIDs.intersection(retainedAlbumIDs)
        result.removedTrackIDs = Set(result.removedTrackIDs.filter {
            scannedTracks[$0] != nil || result.customTrackPaths[$0] != nil
        })
        result.manualTrackAlbumIDs = Set((result.manualTrackAlbumIDs ?? []).filter { scannedTracks[$0] != nil })
        result.lyricOverrides = (result.lyricOverrides ?? [:]).filter {
            scannedTracks[$0.key] != nil || result.customTrackPaths[$0.key] != nil
        }
        return result
    }

    func applying(to scanned: IndexedLibrary) -> IndexedLibrary {
        var artists = Dictionary(uniqueKeysWithValues: scanned.catalog.artists.map { ($0.id, $0) })
        var albums = Dictionary(uniqueKeysWithValues: scanned.catalog.albums.map { ($0.id, $0) })
        var tracks = Dictionary(uniqueKeysWithValues: scanned.catalog.tracks.map { ($0.id, $0) })

        artists.merge(self.artists) { _, edited in edited }
        albums.merge(self.albums) { _, edited in edited }
        tracks.merge(self.tracks) { _, edited in edited }

        let redirects = artistRedirects ?? [:]
        for id in Array(albums.keys) {
            guard var album = albums[id] else { continue }
            let originalIDs = album.allArtistIDs
            let mappedIDs = uniqueArtistIDs(originalIDs.map { redirects[$0] ?? $0 })
            guard originalIDs != mappedIDs, let primary = mappedIDs.first else { continue }
            album.artistID = primary
            album.additionalArtistIDs = mappedIDs.count > 1 ? Array(mappedIDs.dropFirst()) : nil
            album.artistName = mappedIDs.compactMap { artists[$0]?.name }.joined(separator: ", ")
            albums[id] = album
            for trackID in album.trackIDs {
                guard var track = tracks[trackID] else { continue }
                track.albumArtist = album.artistName
                track.artistNames = track.artistNames.map { name in
                    guard let sourceID = originalIDs.first(where: { artists[$0]?.name.prettifyNormalized == name.prettifyNormalized }),
                          let targetID = redirects[sourceID] else { return name }
                    return artists[targetID]?.name ?? name
                }
                tracks[trackID] = track
            }
        }

        removedArtistIDs.forEach { artists.removeValue(forKey: $0) }
        removedAlbumIDs.forEach { albums.removeValue(forKey: $0) }
        removedTrackIDs.forEach { tracks.removeValue(forKey: $0) }

        let artistIDsByName = Dictionary(
            artists.values.map { ($0.name.prettifyNormalized, $0.id) },
            uniquingKeysWith: { first, _ in first }
        )
        for id in Array(albums.keys) {
            guard var album = albums[id] else { continue }

            // Migrate album overrides saved before collaborative releases were supported.
            if (album.additionalArtistIDs ?? []).isEmpty, album.artistName.contains(",") {
                let migratedIDs = LibraryIndexer.splitArtistCredits([album.artistName])
                    .compactMap { artistIDsByName[$0.prettifyNormalized] }
                if let primary = migratedIDs.first, migratedIDs.count > 1 {
                    album.artistID = primary
                    album.additionalArtistIDs = Array(migratedIDs.dropFirst())
                }
            }

            let additional = uniqueArtistIDs(album.additionalArtistIDs ?? [])
                .filter { $0 != album.artistID && artists[$0] != nil }
            album.additionalArtistIDs = additional.isEmpty ? nil : additional
            albums[id] = album
        }

        albums = albums.filter { artists[$0.value.artistID] != nil }
        tracks = tracks.filter { albums[$0.value.albumID] != nil }

        // Songs added after an artist was renamed still carry the old name in their tags.
        var renamedArtists: [String: String] = [:]
        for (id, edited) in self.artists {
            if let original = scanned.catalog.artists.first(where: { $0.id == id }), original.name != edited.name {
                renamedArtists[original.name.prettifyNormalized] = edited.name
            }
        }
        // A song keeps copies of its release's title and credit. Renames live on the
        // release, so copy them down here — a rescan otherwise puts the file's tag
        // values back on every song.
        for (id, track) in tracks {
            var updated = track
            if let album = albums[track.albumID] {
                updated.albumTitle = album.title
                updated.albumArtist = album.artistName
            }
            if !renamedArtists.isEmpty {
                updated.artistNames = track.artistNames.map { renamedArtists[$0.prettifyNormalized] ?? $0 }
            }
            if updated != track { tracks[id] = updated }
        }

        for id in albums.keys {
            albums[id]?.trackIDs = tracks.values
                .filter { $0.albumID == id }
                .sorted(by: Self.trackOrder)
                .map(\.id)
        }
        for id in artists.keys {
            artists[id]?.albumIDs = albums.values
                .filter { $0.allArtistIDs.contains(id) }
                .sorted(by: Self.albumOrder)
                .map(\.id)
        }

        var files = scanned.fileByTrackID
        for (trackID, path) in customTrackPaths where tracks[trackID] != nil {
            files[trackID] = URL(fileURLWithPath: path)
        }
        files = files.filter { tracks[$0.key] != nil }

        let catalog = MusicCatalog(
            revision: Int64(Date().timeIntervalSince1970 * 1_000),
            generatedAt: .now,
            artists: artists.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
            albums: albums.values.sorted(by: Self.albumOrder),
            tracks: tracks.values.sorted(by: Self.trackOrder),
            discoveryStories: discoveryStories
        )
        let validAlbumArtwork = albumArtwork.filter { albums[$0.key] != nil }
        let validArtistArtwork = artistArtwork.filter { artists[$0.key] != nil }
        let validArtistAboutArtwork = (artistAboutArtwork ?? [:]).filter { artists[$0.key] != nil }
        let validLyrics = (lyricOverrides ?? [:]).filter { tracks[$0.key] != nil }
        return IndexedLibrary(
            catalog: catalog,
            fileByTrackID: files,
            issues: scanned.issues,
            customAlbumArtwork: validAlbumArtwork,
            customArtistArtwork: validArtistArtwork,
            customLyrics: validLyrics,
            customArtistAboutArtwork: validArtistAboutArtwork
        )
    }

    private static func albumOrder(_ lhs: MusicAlbum, _ rhs: MusicAlbum) -> Bool {
        if lhs.artistName != rhs.artistName {
            return lhs.artistName.localizedStandardCompare(rhs.artistName) == .orderedAscending
        }
        if lhs.year != rhs.year { return (lhs.year ?? 0) > (rhs.year ?? 0) }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    private static func trackOrder(_ lhs: MusicTrack, _ rhs: MusicTrack) -> Bool {
        if lhs.albumArtist != rhs.albumArtist {
            return lhs.albumArtist.localizedStandardCompare(rhs.albumArtist) == .orderedAscending
        }
        if lhs.albumTitle != rhs.albumTitle {
            return lhs.albumTitle.localizedStandardCompare(rhs.albumTitle) == .orderedAscending
        }
        return (lhs.discNumber, lhs.trackNumber, lhs.title) < (rhs.discNumber, rhs.trackNumber, rhs.title)
    }

    private func uniqueArtistIDs(_ ids: [String]) -> [String] {
        var seen: Set<String> = []
        return ids.filter { seen.insert($0).inserted }
    }
}
