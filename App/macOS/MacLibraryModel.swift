import Foundation
import AppKit
import Combine
import Darwin
import CoreServices
import UniformTypeIdentifiers

@MainActor
final class MacLibraryModel: ObservableObject {
    @Published private(set) var library: IndexedLibrary = .empty {
        didSet { index = MacCatalogIndex(library.catalog) }
    }
    @Published private(set) var isScanning = false
    @Published private(set) var isImporting = false
    @Published private(set) var lastError: String?
    /// Dictionary lookups for the views; the catalog itself only offers linear search.
    private(set) var index = MacCatalogIndex(.empty)

    let server = LibraryServer()
    private(set) var rootURL: URL
    private var scannedLibrary: IndexedLibrary = .empty
    private let editStore = MacLibraryEditStore()
    private var edits: MacLibraryEdits
    private var directoryMonitor: RecursiveLibraryMonitor?
    private var rescanDebounceTask: Task<Void, Never>?
    private var needsAnotherRescan = false
    /// A read-only model for snapshot tests: no server, no folder watching, and
    /// nothing is ever written to the saved edits.
    private let isPreview: Bool

    init(preview library: IndexedLibrary, rootURL: URL, edits: MacLibraryEdits = MacLibraryEdits()) {
        self.rootURL = rootURL
        self.isPreview = true
        let rebased = edits.rebased(to: library)
        self.edits = rebased
        self.scannedLibrary = library
        let edited = rebased.applying(to: library)
        self.library = edited
        self.index = MacCatalogIndex(edited.catalog)
    }

    /// The owner's saved edits, read without changing anything on disk.
    static func savedEditsForPreview() -> MacLibraryEdits {
        MacLibraryEditStore().load()
    }

    init() {
        self.isPreview = false
        let savedPath = UserDefaults.standard.string(forKey: "musicRoot")
        let defaultPath = "/Users/pautov/musicc"
        self.rootURL = URL(fileURLWithPath: savedPath ?? defaultPath, isDirectory: true)
        self.edits = editStore.load()
        server.start()
        startMonitoringLibrary()
        rescan()
    }

    func rescan() {
        guard !isScanning else {
            needsAnotherRescan = true
            return
        }
        isScanning = true
        lastError = nil
        let root = rootURL

        Task { [weak self] in
            do {
                let indexed = try await Task.detached(priority: .userInitiated) {
                    try LibraryIndexer.scan(root: root)
                }.value
                guard let self else { return }
                self.scannedLibrary = indexed
                self.edits = self.edits.rebased(to: indexed)
                try? self.editStore.save(self.edits)
                self.publishEditedLibrary()
                self.startMonitoringLibrary()
                self.isScanning = false
                self.rescanIfPending()
            } catch {
                self?.lastError = error.localizedDescription
                self?.isScanning = false
                self?.rescanIfPending()
            }
        }
    }

    private func rescanIfPending() {
        guard needsAnotherRescan else { return }
        needsAnotherRescan = false
        rescan()
    }

    func clearError() {
        lastError = nil
    }

    func chooseMusicFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose your music folder"
        panel.prompt = "Use Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = rootURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rootURL = url
        UserDefaults.standard.set(url.path, forKey: "musicRoot")
        startMonitoringLibrary()
        rescan()
    }

    func artwork(albumID: String) -> Data? {
        library.artwork(for: albumID)
    }

    func setDiscoveryStories(_ stories: [DiscoveryStory]) {
        edits.discoveryStories = stories.isEmpty ? nil : stories
        persistAndPublish()
    }

    func artistArtwork(artistID: String) -> Data? {
        library.artistArtwork(for: artistID)
    }

    func artistAboutArtwork(artistID: String) -> Data? {
        library.artistAboutArtwork(for: artistID)
    }

    @discardableResult
    func createArtist() -> String {
        let id = StableID.make("custom-artist", UUID().uuidString)
        edits.artists[id] = MusicArtist(id: id, name: "New Artist", sortName: "New Artist", albumIDs: [])
        edits.removedArtistIDs.remove(id)
        persistAndPublish()
        return id
    }

    @discardableResult
    func updateArtist(_ artist: MusicArtist) -> Bool {
        let previousName = library.catalog.artist(id: artist.id)?.name.prettifyNormalized
        var savedArtist = artist
        if let current = library.catalog.artist(id: artist.id) {
            savedArtist.albumIDs = current.albumIDs
            savedArtist.artworkRevision = current.artworkRevision
            savedArtist.aboutArtworkRevision = current.aboutArtworkRevision
        }
        edits.artists[artist.id] = savedArtist
        edits.removedArtistIDs.remove(artist.id)
        for album in currentAlbums.filter({ $0.allArtistIDs.contains(artist.id) }) {
            var updated = album
            updated.artistName = artistCredit(for: updated, replacing: artist)
            edits.albums[updated.id] = updated
            for track in currentTracks.filter({ $0.albumID == album.id }) {
                var updatedTrack = track
                updatedTrack.albumArtist = updated.artistName
                if let previousName {
                    updatedTrack.artistNames = updatedTrack.artistNames.map {
                        $0.prettifyNormalized == previousName ? artist.name : $0
                    }
                }
                edits.tracks[updatedTrack.id] = updatedTrack
            }
        }
        persistAndPublish()
        return lastError == nil
    }

    func deleteArtist(id: String) {
        edits.removedArtistIDs.insert(id)
        for album in currentAlbums.filter({ $0.allArtistIDs.contains(id) }) {
            var updated = album
            let remaining = album.allArtistIDs.filter { $0 != id }
            guard let newPrimary = remaining.first else {
                deleteAlbum(id: album.id, publish: false)
                continue
            }
            updated.artistID = newPrimary
            let additional = Array(remaining.dropFirst())
            updated.additionalArtistIDs = additional.isEmpty ? nil : additional
            updated.artistName = artistCredit(for: updated, excluding: id)
            edits.albums[updated.id] = updated
            for track in currentTracks.filter({ $0.albumID == album.id }) {
                var updatedTrack = track
                updatedTrack.albumArtist = updated.artistName
                edits.tracks[updatedTrack.id] = updatedTrack
            }
        }
        edits.artistArtwork.removeValue(forKey: id)
        edits.artistAboutArtwork?.removeValue(forKey: id)
        persistAndPublish()
    }

    @discardableResult
    func createAlbum(artistID: String? = nil) -> String? {
        guard let artist = artistID.flatMap({ library.catalog.artist(id: $0) }) ?? library.catalog.artists.first else { return nil }
        let id = StableID.make("custom-album", UUID().uuidString)
        edits.albums[id] = MusicAlbum(
            id: id,
            title: "New Album",
            artistID: artist.id,
            artistName: artist.name,
            releaseType: .album,
            year: Calendar.current.component(.year, from: .now),
            genre: nil,
            artworkTrackID: nil,
            trackIDs: []
        )
        edits.removedAlbumIDs.remove(id)
        persistAndPublish()
        return id
    }

    func updateAlbum(_ album: MusicAlbum) {
        var value = album
        if let current = library.catalog.album(id: album.id) {
            value.artworkRevision = current.artworkRevision
            value.trackIDs = current.trackIDs
        }
        let additional = uniqueArtistIDs(album.additionalArtistIDs ?? [])
            .filter { $0 != album.artistID && library.catalog.artist(id: $0) != nil }
        value.additionalArtistIDs = additional.isEmpty ? nil : additional
        value.artistName = artistCredit(for: value)
        edits.albums[value.id] = value
        edits.removedAlbumIDs.remove(value.id)
        for track in currentTracks.filter({ $0.albumID == value.id }) {
            var updated = track
            updated.albumTitle = value.title
            updated.albumArtist = value.artistName
            updated.year = value.year
            updated.genre = value.genre
            edits.tracks[updated.id] = updated
        }
        persistAndPublish()
    }

    func deleteAlbum(id: String) {
        deleteAlbum(id: id, publish: true)
    }

    @discardableResult
    func importTracks(into albumID: String) async -> [String] {
        let panel = NSOpenPanel()
        panel.title = "Add audio tracks"
        panel.prompt = "Add Tracks"
        panel.allowedContentTypes = AudioFileSupport.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return [] }
        return await importTracks(panel.urls, into: albumID)
    }

    @discardableResult
    func importTracks(_ urls: [URL], into albumID: String) async -> [String] {
        guard let album = library.catalog.album(id: albumID) else { return [] }
        guard !isImporting else { return [] }
        isImporting = true
        defer { isImporting = false }
        var created: [String] = []
        for url in urls where AudioFileSupport.supports(url) {
            if let existing = scannedLibrary.fileByTrackID.first(where: { $0.value.standardizedFileURL == url.standardizedFileURL })?.key,
               var track = library.catalog.track(id: existing) {
                track.albumID = album.id
                track.albumTitle = album.title
                track.albumArtist = album.artistName
                updateTrack(track)
                created.append(existing)
                continue
            }
            let imported: MacImportedAudio
            do {
                imported = try await Task.detached(priority: .utility) {
                    try MacAudioImporter.importFile(at: url)
                }.value
            } catch {
                lastError = "Could not import \(url.lastPathComponent): \(error.localizedDescription)"
                continue
            }
            let id = imported.id
            guard library.catalog.track(id: id) == nil else { continue }
            let metadata = imported.metadata
            let artists = metadata.artists.isEmpty ? [album.artistName] : metadata.artists
            edits.tracks[id] = MusicTrack(
                id: id,
                title: metadata.title ?? imported.sourceTitle,
                artistNames: artists,
                albumID: album.id,
                albumTitle: album.title,
                albumArtist: album.artistName,
                year: metadata.year ?? album.year,
                genre: metadata.genre ?? album.genre,
                trackNumber: max(metadata.trackNumber, currentTracks.filter { $0.albumID == album.id }.count + created.count + 1),
                discNumber: max(metadata.discNumber, 1),
                duration: metadata.duration,
                fileExtension: imported.destination.pathExtension.lowercased(),
                hasArtwork: metadata.hasArtwork,
                hasLyrics: metadata.lyrics != nil,
                hasSyncedLyrics: metadata.syncedLyrics != nil,
                fileSize: imported.checksum.byteCount,
                audioRevision: imported.audioRevision
            )
            edits.customTrackPaths[id] = imported.destination.path
            edits.removedTrackIDs.remove(id)
            created.append(id)
        }
        persistAndPublish()
        return created
    }

    func updateTrack(_ track: MusicTrack) {
        var value = track
        if let album = library.catalog.album(id: track.albumID) {
            value.albumTitle = album.title
            value.albumArtist = album.artistName
        }
        edits.tracks[value.id] = value
        if let scanned = scannedLibrary.catalog.track(id: value.id), scanned.albumID != value.albumID {
            var overrides = edits.manualTrackAlbumIDs ?? []
            overrides.insert(value.id)
            edits.manualTrackAlbumIDs = overrides
        } else {
            edits.manualTrackAlbumIDs?.remove(value.id)
        }
        edits.removedTrackIDs.remove(value.id)
        persistAndPublish()
    }

    func deleteTrack(id: String) {
        edits.removedTrackIDs.insert(id)
        edits.customTrackPaths.removeValue(forKey: id)
        edits.manualTrackAlbumIDs?.remove(id)
        edits.lyricOverrides?.removeValue(forKey: id)
        persistAndPublish()
    }

    func lyrics(for trackID: String) -> LyricsPayload {
        library.lyrics(for: trackID)
    }

    func updateLyrics(trackID: String, source: String) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        var values = edits.lyricOverrides ?? [:]
        if trimmed.isEmpty {
            values.removeValue(forKey: trackID)
        } else {
            let synced = SyncedLyricsParser.parse(trimmed)
            values[trackID] = LyricsPayload(plain: synced.isEmpty ? trimmed : nil, synced: synced)
        }
        edits.lyricOverrides = values
        if var track = library.catalog.track(id: trackID) {
            let payload = values[trackID]
            track.hasLyrics = payload?.plain?.prettifyNilIfEmpty != nil
                || (payload == nil && scannedLibrary.catalog.track(id: trackID)?.hasLyrics == true)
            track.hasSyncedLyrics = !(payload?.synced.isEmpty ?? true)
                || (payload == nil && scannedLibrary.catalog.track(id: trackID)?.hasSyncedLyrics == true)
            edits.tracks[trackID] = track
        }
        persistAndPublish()
    }

    func chooseLyricsFile() -> String? {
        let panel = NSOpenPanel()
        panel.title = "Choose lyrics"
        panel.prompt = "Use Lyrics"
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    func mergeArtist(_ sourceID: String, into targetID: String) {
        guard sourceID != targetID,
              let target = library.catalog.artist(id: targetID),
              library.catalog.artist(id: sourceID) != nil else { return }
        for album in currentAlbums where album.allArtistIDs.contains(sourceID) {
            var updated = album
            let ids = album.allArtistIDs.map { $0 == sourceID ? targetID : $0 }
            let unique = uniqueArtistIDs(ids)
            guard let primary = unique.first else { continue }
            updated.artistID = primary
            updated.additionalArtistIDs = unique.count > 1 ? Array(unique.dropFirst()) : nil
            updated.artistName = unique.compactMap { id in
                id == targetID ? target.name : library.catalog.artist(id: id)?.name
            }.joined(separator: ", ")
            edits.albums[updated.id] = updated
            for track in currentTracks where track.albumID == album.id {
                var changed = track
                changed.albumArtist = updated.artistName
                changed.artistNames = uniqueArtistNames(changed.artistNames, replacing: sourceID, with: target)
                edits.tracks[changed.id] = changed
            }
        }
        if edits.artistArtwork[targetID] == nil, let artwork = library.artistArtwork(for: sourceID) {
            edits.artistArtwork[targetID] = artwork
        }
        if edits.artistAboutArtwork?[targetID] == nil,
           let artwork = library.artistAboutArtwork(for: sourceID) {
            var aboutArtwork = edits.artistAboutArtwork ?? [:]
            aboutArtwork[targetID] = artwork
            edits.artistAboutArtwork = aboutArtwork
        }
        var redirects = edits.artistRedirects ?? [:]
        redirects[sourceID] = targetID
        for (source, destination) in redirects where destination == sourceID {
            redirects[source] = targetID
        }
        edits.artistRedirects = redirects
        edits.removedArtistIDs.insert(sourceID)
        edits.artistArtwork.removeValue(forKey: sourceID)
        edits.artistAboutArtwork?.removeValue(forKey: sourceID)
        persistAndPublish()
    }

    func mergeAlbum(_ sourceID: String, into targetID: String) {
        guard sourceID != targetID,
              let source = library.catalog.album(id: sourceID),
              let target = library.catalog.album(id: targetID) else { return }
        var overrides = edits.manualTrackAlbumIDs ?? []
        for track in currentTracks where track.albumID == source.id {
            var changed = track
            changed.albumID = target.id
            changed.albumTitle = target.title
            changed.albumArtist = target.artistName
            edits.tracks[changed.id] = changed
            overrides.insert(changed.id)
        }
        edits.manualTrackAlbumIDs = overrides
        edits.removedAlbumIDs.insert(sourceID)
        edits.albumArtwork.removeValue(forKey: sourceID)
        persistAndPublish()
    }

    func createEditsBackup() {
        do {
            try editStore.createBackup()
            lastError = nil
        } catch {
            lastError = "Could not create backup: \(error.localizedDescription)"
        }
    }

    func undoLastEdit() {
        guard let restored = editStore.restoreLatestBackup() else {
            lastError = "There is no edit to undo."
            return
        }
        edits = restored.rebased(to: scannedLibrary)
        publishEditedLibrary()
        lastError = nil
    }

    var editBackupCount: Int { editStore.backupCount }

    @discardableResult
    func createPlaylist() -> UUID {
        guard !isPreview else { return UUID() }
        var state = server.latestUserState
        let playlist = MusicPlaylist(name: "New Playlist")
        state.playlists.append(playlist)
        state.touch()
        server.replaceUserState(state)
        return playlist.id
    }

    func updatePlaylist(_ playlist: MusicPlaylist) {
        guard !isPreview else { return }
        var state = server.latestUserState
        guard let index = state.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        var updated = playlist
        updated.updatedAt = .now
        state.playlists[index] = updated
        state.touch()
        server.replaceUserState(state)
    }

    func deletePlaylist(id: UUID) {
        guard !isPreview else { return }
        var state = server.latestUserState
        state.playlists.removeAll { $0.id == id }
        var tombstones = state.deletedPlaylistIDs ?? [:]
        tombstones[id] = .now
        state.deletedPlaylistIDs = tombstones
        state.touch()
        server.replaceUserState(state)
    }

    func choosePlaylistCover() -> Data? {
        guard let data = chooseImage(), let image = NSImage(data: data) else { return nil }
        let side: CGFloat = 900
        let target = NSRect(x: 0, y: 0, width: side, height: side)
        let sourceSide = min(image.size.width, image.size.height)
        let source = NSRect(
            x: (image.size.width - sourceSide) / 2,
            y: (image.size.height - sourceSide) / 2,
            width: sourceSide,
            height: sourceSide
        )
        let canvas = NSImage(size: target.size)
        canvas.lockFocus()
        image.draw(in: target, from: source, operation: .copy, fraction: 1)
        canvas.unlockFocus()
        guard let tiff = canvas.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    func setArtistArtwork(_ data: Data?, artistID: String) {
        edits.artistArtwork[artistID] = data
        if var artist = library.catalog.artist(id: artistID) {
            artist.artworkRevision = Int64(Date().timeIntervalSince1970 * 1_000)
            edits.artists[artistID] = artist
        }
        persistAndPublish()
    }

    func setArtistAboutArtwork(_ data: Data?, artistID: String) {
        var artwork = edits.artistAboutArtwork ?? [:]
        artwork[artistID] = data
        edits.artistAboutArtwork = artwork.isEmpty ? nil : artwork
        if var artist = library.catalog.artist(id: artistID) {
            artist.aboutArtworkRevision = Int64(Date().timeIntervalSince1970 * 1_000)
            edits.artists[artistID] = artist
        }
        persistAndPublish()
    }

    func setAlbumArtwork(_ data: Data?, albumID: String) {
        edits.albumArtwork[albumID] = data
        if var album = library.catalog.album(id: albumID) {
            album.artworkRevision = Int64(Date().timeIntervalSince1970 * 1_000)
            edits.albums[albumID] = album
        }
        persistAndPublish()
    }

    func chooseImage() -> Data? {
        let panel = NSOpenPanel()
        panel.title = "Choose artwork"
        panel.prompt = "Use Artwork"
        panel.allowedContentTypes = [.png, .jpeg, .heic]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return try? Data(contentsOf: url)
    }

    private var currentAlbums: [MusicAlbum] { library.catalog.albums }
    private var currentTracks: [MusicTrack] { library.catalog.tracks }

    private func artistCredit(
        for album: MusicAlbum,
        replacing replacement: MusicArtist? = nil,
        excluding excludedID: String? = nil
    ) -> String {
        let names = album.allArtistIDs.compactMap { id -> String? in
            guard id != excludedID else { return nil }
            if replacement?.id == id { return replacement?.name }
            return library.catalog.artist(id: id)?.name
        }
        return names.isEmpty ? album.artistName : names.joined(separator: ", ")
    }

    private func uniqueArtistIDs(_ ids: [String]) -> [String] {
        var seen: Set<String> = []
        return ids.filter { seen.insert($0).inserted }
    }

    private func uniqueArtistNames(
        _ names: [String],
        replacing sourceID: String,
        with target: MusicArtist
    ) -> [String] {
        let sourceName = library.catalog.artist(id: sourceID)?.name.prettifyNormalized
        var seen: Set<String> = []
        return names.map { $0.prettifyNormalized == sourceName ? target.name : $0 }.filter {
            seen.insert($0.prettifyNormalized).inserted
        }
    }

    private func deleteAlbum(id: String, publish: Bool) {
        edits.removedAlbumIDs.insert(id)
        for track in currentTracks.filter({ $0.albumID == id }) {
            edits.removedTrackIDs.insert(track.id)
            edits.customTrackPaths.removeValue(forKey: track.id)
        }
        edits.albumArtwork.removeValue(forKey: id)
        if publish { persistAndPublish() }
    }

    private func persistAndPublish() {
        guard !isPreview else {
            publishEditedLibrary()
            return
        }
        do {
            try editStore.save(edits)
            lastError = nil
        } catch {
            lastError = "Could not save edits: \(error.localizedDescription)"
        }
        publishEditedLibrary()
    }

    private func publishEditedLibrary() {
        library = edits.applying(to: scannedLibrary)
        guard !isPreview else { return }
        server.update(library: library)
    }

    private func startMonitoringLibrary() {
        directoryMonitor = nil
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return }
        directoryMonitor = RecursiveLibraryMonitor(root: rootURL) { [weak self] in
            Task { @MainActor [weak self] in self?.scheduleAutomaticRescan() }
        }
    }

    private func scheduleAutomaticRescan() {
        rescanDebounceTask?.cancel()
        rescanDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.rescan()
        }
    }
}

private final class RecursiveLibraryMonitor {
    private var stream: FSEventStreamRef?
    private let onChange: () -> Void

    init?(root: URL, onChange: @escaping () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<RecursiveLibraryMonitor>.fromOpaque(info).takeUnretainedValue().onChange()
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [root.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            flags
        ) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            return nil
        }
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

private struct MacImportedAudio: Sendable {
    let id: String
    let sourceTitle: String
    let destination: URL
    let metadata: FLACMetadata
    let checksum: AudioChecksum
    let audioRevision: Int64
}

private enum MacAudioImporter {
    static func importFile(at source: URL) throws -> MacImportedAudio {
        let metadata = try AudioMetadataReader.read(from: source)
        let checksum = try AudioIntegrity.checksum(for: source)
        let id = StableID.make("imported-track", checksum.sha256)
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("prettify/Imported Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("\(id).\(source.pathExtension.lowercased())")
        if source.standardizedFileURL != destination.standardizedFileURL {
            if (try? AudioIntegrity.checksum(for: destination)) != checksum {
                let temporary = folder.appendingPathComponent("\(UUID().uuidString).partial")
                defer { try? FileManager.default.removeItem(at: temporary) }
                try FileManager.default.copyItem(at: source, to: temporary)
                guard try AudioIntegrity.checksum(for: temporary) == checksum else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
        }
        let modifiedAt = try destination.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return MacImportedAudio(
            id: id,
            sourceTitle: source.deletingPathExtension().lastPathComponent,
            destination: destination,
            metadata: metadata,
            checksum: checksum,
            audioRevision: Int64((modifiedAt ?? .now).timeIntervalSince1970 * 1_000_000)
        )
    }
}
