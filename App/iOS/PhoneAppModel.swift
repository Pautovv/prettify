import Foundation
import Combine
import UIKit
import ImageIO

@MainActor
final class PhoneAppModel: ObservableObject {
    enum ConnectionState: Equatable {
        case searching
        case syncing
        case online(String)
        case offline
        case failed(String)
    }

    @Published private(set) var catalog: MusicCatalog
    @Published private(set) var userState: UserLibraryState
    @Published private(set) var connectionState: ConnectionState = .searching
    @Published private(set) var downloadingTrackIDs: Set<String> = []
    @Published private(set) var downloadedTrackIDs: Set<String> = [] {
        didSet { if downloadedTrackIDs != oldValue { refreshStorageUsage() } }
    }
    @Published private(set) var downloadProgressByTrackID: [String: Double] = [:]
    @Published private(set) var downloadFailuresByTrackID: [String: String] = [:]
    @Published private(set) var pendingPlaybackTrackID: String?
    @Published private(set) var playbackErrorMessage: String?
    @Published private(set) var libraryIssues: [IndexingIssue] = []
    @Published private(set) var lastSyncDate: Date?
    @Published var selectedTab: AppTab = .home
    @Published var playerPresented = false
    @Published var sidebarPresented = false
    @Published var createSheetPresented = false
    /// A page to open in the current tab, asked for from a sheet or the full player.
    @Published private(set) var navigationRequest: NavigationRequest?

    struct NavigationRequest: Equatable {
        enum Destination: Equatable {
            case album(MusicAlbum)
            case artist(MusicArtist)
            case playlist(MusicPlaylist)
        }

        let id = UUID()
        let destination: Destination
    }

    /// Spotify closes the full player and opens the page inside the app.
    func navigate(to destination: NavigationRequest.Destination) {
        playerPresented = false
        navigationRequest = NavigationRequest(destination: destination)
    }
    @Published private(set) var recentlyPlayedTrackIDs: [String] = []
    /// `player` is its own observable object, so views that only observe the model
    /// would never see a song start. These mirror the two pieces of player state the
    /// rest of the UI reacts to, and they change only when the song or playback does.
    @Published private(set) var nowPlayingTrackID: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var recentContexts: [RecentContext] = []
    /// The album, playlist, artist or Liked Songs the queue was started from.
    @Published private(set) var nowPlayingContextID: String?

    let discovery = BonjourDiscovery()
    let player = AudioPlayer()
    private var baseURL: URL?
    private var discoveryObservation: AnyCancellable?
    private var syncTask: Task<Void, Never>?
    private var automaticSyncTask: Task<Void, Never>?
    private var pendingDownloadTask: Task<Void, Never>?
    private var needsPendingDownloadPass = false
    private var pendingDownloadRequestID = UUID()
    private var cachePruningTask: Task<Void, Never>?
    private var scheduledUploadTask: Task<Void, Never>?
    private var playbackSaveTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var playbackRequestID = UUID()
    private var activeAudioTasks: [String: Task<URL, Error>] = [:]
    private var downloadRetryAfter: [String: Date] = [:]
    private var manualDownloadTrackIDs: Set<String> = []
    private var downloadedAudioRevisions: [String: Int64] = [:]
    private var trackByID: [String: MusicTrack] = [:]
    private var albumByID: [String: MusicAlbum] = [:]
    private var artistByID: [String: MusicArtist] = [:]
    private var releasesByArtistID: [String: [MusicAlbum]] = [:]
    private var tracksByArtistID: [String: [MusicTrack]] = [:]
    private var isSynchronizing = false
    private var isForeground = true
    private let stateDiskWriter = UserStateDiskWriter()
    private var nowPlayingArtworkTask: Task<Void, Never>?
    private static let recentContextsKey = "prettify.recentContexts"
    private var artworkImageCache: NSCache<NSString, UIImage> { Self.artworkCache }

    /// Decoded covers, shared so a view can show a cached cover on its very first
    /// frame instead of flashing a placeholder.
    nonisolated(unsafe) static let artworkCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 160 * 1_024 * 1_024
        return cache
    }()

    nonisolated static func artworkCacheKey(albumID: String, revision: Int64?, maxPixelSize: Int) -> NSString {
        "album-\(albumID)-\(revision ?? 0)-\(maxPixelSize)" as NSString
    }

    nonisolated static func cachedArtwork(albumID: String, revision: Int64?, maxPixelSize: Int) -> UIImage? {
        artworkCache.object(forKey: artworkCacheKey(albumID: albumID, revision: revision, maxPixelSize: maxPixelSize))
    }

    init() {
        catalog = Self.load(MusicCatalog.self, from: Self.catalogURL) ?? .empty
        userState = Self.load(UserLibraryState.self, from: Self.stateURL) ?? .initial
        recentlyPlayedTrackIDs = UserDefaults.standard.stringArray(forKey: "prettify.recentlyPlayedTrackIDs") ?? []
        if let data = UserDefaults.standard.data(forKey: Self.recentContextsKey),
           let stored = try? JSONDecoder.prettify.decode([RecentContext].self, from: data) {
            recentContexts = stored
        }
        rebuildCatalogIndexes()
        downloadedAudioRevisions = Self.load([String: Int64].self, from: Self.downloadRevisionsURL) ?? [:]
        downloadedTrackIDs = Self.existingDownloads(in: catalog)
        manualDownloadTrackIDs = Self.load(Set<String>.self, from: Self.manualDownloadsURL) ?? []

        discoveryObservation = discovery.$baseURL
            .compactMap { $0 }
            .removeDuplicates()
            .sink { [weak self] url in
                Task { @MainActor in self?.connect(to: url) }
            }

        player.onNowPlayingChanged = { [weak self] in
            self?.mirrorNowPlayingState()
        }
        player.onTrackFinished = { [weak self] in
            Task { @MainActor in self?.playNext(userInitiated: false) }
        }
        player.onNextRequested = { [weak self] in
            Task { @MainActor in self?.playNext() }
        }
        player.onPreviousRequested = { [weak self] in
            Task { @MainActor in self?.playPrevious() }
        }
        player.onPlaybackStateChanged = { [weak self] in
            Task { @MainActor in self?.schedulePlaybackSnapshotSave() }
        }
        player.onPlaybackFailed = { [weak self] error in
            self?.playbackErrorMessage = error.localizedDescription
        }
        player.onAudioUnavailable = { [weak self] track, position in
            guard let self else { return }
            self.queuePlayback(track, queue: self.player.queue, source: self.player.playbackSource,
                startAt: position)
        }
        restorePlaybackSnapshot()
        mirrorNowPlayingState()
        refreshStorageUsage()
        discovery.start()
    }

    private func mirrorNowPlayingState() {
        let trackID = player.currentTrack?.id
        if nowPlayingTrackID != trackID {
            nowPlayingTrackID = trackID
            refreshNowPlayingArtwork()
        }
        if isPlaying != player.isPlaying { isPlaying = player.isPlaying }
    }

    /// Every way a song can become current — a tap, the next song, a Lock Screen
    /// skip or a restored session — passes through here, so the cover always follows.
    private func refreshNowPlayingArtwork() {
        nowPlayingArtworkTask?.cancel()
        guard let track = player.currentTrack else { return }
        let album = albumByID[track.albumID]
        nowPlayingArtworkTask = Task { [weak self] in
            guard let self else { return }
            let image = await self.artworkImage(albumID: track.albumID, revision: album?.artworkRevision, maxPixelSize: 800)
            guard !Task.isCancelled else { return }
            self.player.setNowPlayingArtwork(image, albumID: track.albumID)
        }
    }

    private func recordRecentContext(_ source: PlaybackSource) {
        guard let context = source.recentContext else { return }
        recentContexts = RecentContext.recording(context, in: recentContexts)
        if let data = try? JSONEncoder.prettify.encode(recentContexts) {
            UserDefaults.standard.set(data, forKey: Self.recentContextsKey)
        }
    }

    /// When the user last played from this context, if ever.
    func lastPlayed(_ kind: RecentContext.Kind, id: String) -> Date? {
        recentContexts.first { $0.kind == kind && $0.id == id }?.playedAt
    }

    /// True while the mini player occupies the bottom of the screen.
    var isMiniPlayerVisible: Bool { nowPlayingTrackID != nil }

    var likedTracks: [MusicTrack] {
        catalog.tracks.filter { userState.likedTrackIDs.contains($0.id) }
    }

    var pinnedPlaylists: [MusicPlaylist] {
        userState.playlists.filter(\.isPinned)
    }

    /// Disk usage is measured off the main thread and only when downloads change;
    /// views used to walk the downloads folder on every redraw.
    @Published private(set) var downloadedStorageBytes: Int64 = 0
    @Published private(set) var streamCacheStorageBytes: Int64 = 0
    private var storageMeasurementTask: Task<Void, Never>?

    var downloadedStorageDescription: String {
        ByteCountFormatter.string(fromByteCount: downloadedStorageBytes, countStyle: .file)
    }

    var streamCacheStorageDescription: String {
        ByteCountFormatter.string(fromByteCount: streamCacheStorageBytes, countStyle: .file)
    }

    func refreshStorageUsage() {
        storageMeasurementTask?.cancel()
        let downloads = Self.downloadsDirectory
        let cache = Self.streamCacheDirectory
        storageMeasurementTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let sizes = await Task.detached(priority: .utility) {
                (Self.directorySize(downloads), Self.directorySize(cache))
            }.value
            guard !Task.isCancelled, let self else { return }
            if self.downloadedStorageBytes != sizes.0 { self.downloadedStorageBytes = sizes.0 }
            if self.streamCacheStorageBytes != sizes.1 { self.streamCacheStorageBytes = sizes.1 }
        }
    }

    func downloadProgress(for tracks: [MusicTrack]) -> Double? {
        let progress = collectionDownloadProgress(for: tracks)
        return progress.totalCount == 0 || progress.isComplete ? nil : progress.fraction
    }

    func collectionDownloadProgress(for tracks: [MusicTrack]) -> CollectionDownloadProgress {
        CollectionDownloadProgress(trackIDs: tracks.map(\.id), downloadedIDs: downloadedTrackIDs,
            transferProgress: downloadProgressByTrackID)
    }

    func downloadStatus(for tracks: [MusicTrack]) -> String? {
        guard let progress = downloadProgress(for: tracks) else { return nil }
        let isActive = tracks.contains { downloadingTrackIDs.contains($0.id) }
        if !isActive {
            switch connectionState {
            case .offline, .failed, .searching: return "Waiting for Mac"
            case .online, .syncing:
                return tracks.contains { downloadFailuresByTrackID[$0.id] != nil } ? "Retrying after error" : "Queued"
            }
        }
        return "Downloading \(Int(progress * 100))%"
    }

    func connect(to url: URL) {
        guard baseURL != url || connectionState == .offline || automaticSyncTask == nil else { return }
        baseURL = url
        syncTask?.cancel()
        automaticSyncTask?.cancel()
        automaticSyncTask = Task { [weak self] in
            guard let self else { return }
            await self.synchronize()
            while !Task.isCancelled {
                let interval: Duration = ProcessInfo.processInfo.isLowPowerModeEnabled ? .seconds(30) : .seconds(15)
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                if self.isForeground { await self.refreshIfNeeded() }
            }
        }
    }

    func retryConnection() {
        connectionState = .searching
        discovery.stop()
        discovery.start()
        if baseURL != nil { Task { await synchronize() } }
    }

    func synchronize(catalogChanged: Bool = true, stateChanged: Bool = true) async {
        guard !isSynchronizing else { return }
        guard let baseURL else {
            connectionState = .offline
            return
        }
        isSynchronizing = true
        defer { isSynchronizing = false }
        if catalogChanged { connectionState = .syncing }
        do {
            if catalogChanged {
                let catalogURL = baseURL.appendingPathComponent("v1/catalog")
                let (catalogData, catalogResponse) = try await URLSession.shared.data(from: catalogURL)
                try Self.validate(catalogResponse)
                let remoteCatalog = try await Task.detached(priority: .utility) {
                    try JSONDecoder.prettify.decode(MusicCatalog.self, from: catalogData)
                }.value
                let indexes = await Task.detached(priority: .utility) {
                    PhoneCatalogIndexes(catalog: remoteCatalog)
                }.value
                applyCatalogIndexes(indexes)
                catalog = remoteCatalog
                let catalogFile = Self.catalogURL
                try? await Task.detached(priority: .utility) {
                    try catalogData.write(to: catalogFile, options: .atomic)
                }.value
                reconcileDownloads(with: remoteCatalog)
                pruneStreamCache()
            }

            if stateChanged {
                let stateURL = baseURL.appendingPathComponent("v1/state")
                let (stateData, stateResponse) = try await URLSession.shared.data(from: stateURL)
                try Self.validate(stateResponse)
                let remoteState = try await Task.detached(priority: .utility) {
                    try JSONDecoder.prettify.decode(UserLibraryState.self, from: stateData)
                }.value

                if userState != remoteState {
                    var merged = UserLibraryState.merge(userState, remoteState)
                    var comparableMerged = merged
                    var comparableRemote = remoteState
                    comparableMerged.revision = 0
                    comparableRemote.revision = 0
                    if comparableMerged == comparableRemote {
                        userState = remoteState
                        saveUserState()
                    } else {
                        merged.revision = max(userState.revision, remoteState.revision)
                        merged.touch()
                        userState = merged
                        saveUserState()
                        try await uploadState()
                    }
                }
            }

            connectionState = .online(baseURL.host ?? "Mac")
            lastSyncDate = .now
            if catalogChanged { await fetchDiagnostics() }
            schedulePendingDownloads()
        } catch is CancellationError {
            return
        } catch PrettifyPhoneError.stateConflict {
            connectionState = .online(baseURL.host ?? "Mac")
        } catch {
            connectionState = catalog.tracks.isEmpty ? .failed(error.localizedDescription) : .offline
        }
    }

    func toggleLike(_ track: MusicTrack) {
        setLiked(track, liked: !isLiked(track))
    }

    func isFollowing(_ artist: MusicArtist) -> Bool {
        userState.followedArtistIDs?.contains(artist.id) ?? false
    }

    func isAlbumSaved(_ album: MusicAlbum) -> Bool {
        userState.savedAlbumIDs?.contains(album.id) ?? false
    }

    func toggleSavedAlbum(_ album: MusicAlbum) {
        var updated = userState
        let isSaved = !(updated.savedAlbumIDs?.contains(album.id) ?? false)
        var ids = updated.savedAlbumIDs ?? []
        if isSaved { ids.insert(album.id) } else { ids.remove(album.id) }
        updated.savedAlbumIDs = ids.isEmpty ? nil : ids
        var changes = updated.albumSaveChanges ?? [:]
        changes[album.id] = AlbumSaveChange(isSaved: isSaved, changedAt: .now)
        updated.albumSaveChanges = changes
        commit(updated)
    }

    func tracks(in album: MusicAlbum) -> [MusicTrack] {
        album.trackIDs.compactMap { trackByID[$0] }
    }

    func album(id: String) -> MusicAlbum? { albumByID[id] }
    func artist(id: String) -> MusicArtist? { artistByID[id] }
    func track(id: String) -> MusicTrack? { trackByID[id] }

    func releases(for artist: MusicArtist) -> [MusicAlbum] {
        releasesByArtistID[artist.id] ?? []
    }

    func tracks(for artist: MusicArtist) -> [MusicTrack] {
        tracksByArtistID[artist.id] ?? []
    }

    private func rebuildCatalogIndexes() {
        applyCatalogIndexes(PhoneCatalogIndexes(catalog: catalog))
    }

    private func applyCatalogIndexes(_ indexes: PhoneCatalogIndexes) {
        trackByID = indexes.tracks
        albumByID = indexes.albums
        artistByID = indexes.artists
        releasesByArtistID = indexes.releasesByArtist
        tracksByArtistID = indexes.tracksByArtist
    }

    var recentlyPlayedTracks: [MusicTrack] {
        recentlyPlayedTrackIDs.compactMap { trackByID[$0] }
    }

    func toggleFollow(_ artist: MusicArtist) {
        var updated = userState
        let isFollowing = !(updated.followedArtistIDs?.contains(artist.id) ?? false)
        var ids = updated.followedArtistIDs ?? []
        if isFollowing { ids.insert(artist.id) } else { ids.remove(artist.id) }
        updated.followedArtistIDs = ids.isEmpty ? nil : ids
        var changes = updated.artistFollowChanges ?? [:]
        changes[artist.id] = ArtistFollowChange(isFollowing: isFollowing, changedAt: .now)
        updated.artistFollowChanges = changes
        commit(updated)
    }

    func setLiked(_ track: MusicTrack, liked: Bool) {
        var updated = userState
        if liked {
            updated.likedTrackIDs.insert(track.id)
        } else {
            updated.likedTrackIDs.remove(track.id)
        }
        var changes = updated.likedTrackChanges ?? [:]
        changes[track.id] = LikedTrackChange(isLiked: liked, changedAt: .now)
        updated.likedTrackChanges = changes
        commit(updated)
        if liked, userState.likedSongsDownloaded {
            schedulePendingDownloads()
        } else if !liked {
            removeDownloadsNoLongerRequested(candidateTrackIDs: [track.id])
        }
    }

    func isLiked(_ track: MusicTrack) -> Bool {
        userState.likedTrackIDs.contains(track.id)
    }

    @discardableResult
    func createPlaylist(named name: String, trackIDs: [String] = []) -> MusicPlaylist? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var seen = Set<String>()
        let unique = trackIDs.filter { trackByID[$0] != nil && seen.insert($0).inserted }
        let now = Date.now
        let playlist = MusicPlaylist(
            name: trimmed,
            trackIDs: unique,
            trackAddedAt: unique.isEmpty ? nil : Dictionary(uniqueKeysWithValues: unique.map { ($0, now) })
        )
        var updated = userState
        updated.playlists.append(playlist)
        commit(updated)
        return playlist
    }

    func setPlaylistArtwork(_ data: Data?, playlistID: UUID) {
        guard let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var updated = userState
        updated.playlists[index].artworkData = data
        updated.playlists[index].updatedAt = .now
        commit(updated)
    }

    func setPlaylistHeaderColor(_ hex: String?, playlistID: UUID) {
        guard let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var updated = userState
        updated.playlists[index].headerColorHex = hex
        updated.playlists[index].updatedAt = .now
        commit(updated)
    }

    func setPlaylistSort(_ sort: MusicPlaylistSort, playlistID: UUID) {
        guard let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var updated = userState
        updated.playlists[index].sortOrder = sort
        updated.playlists[index].updatedAt = .now
        commit(updated)
    }

    func updateProfile(nickname: String, bio: String, avatarData: Data?) {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = userState
        updated.profile.nickname = trimmed
        updated.profile.bio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.profile.avatarData = avatarData
        updated.profileUpdatedAt = .now
        commit(updated)
    }

    func renamePlaylist(_ playlistID: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var updated = userState
        updated.playlists[index].name = trimmed
        updated.playlists[index].updatedAt = .now
        commit(updated)
    }

    func setPlaylistPinned(_ playlistID: UUID, pinned: Bool) {
        guard let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var updated = userState
        updated.playlists[index].isPinned = pinned
        updated.playlists[index].updatedAt = .now
        commit(updated)
    }

    func deletePlaylist(_ playlist: MusicPlaylist) {
        var updated = userState
        updated.playlists.removeAll { $0.id == playlist.id }
        var tombstones = updated.deletedPlaylistIDs ?? [:]
        tombstones[playlist.id] = .now
        updated.deletedPlaylistIDs = tombstones
        commit(updated)
    }

    func add(_ track: MusicTrack, to playlistID: UUID) {
        guard let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        guard !userState.playlists[index].trackIDs.contains(track.id) else { return }
        var updated = userState
        updated.playlists[index].trackIDs.append(track.id)
        var dates = updated.playlists[index].trackAddedAt ?? [:]
        dates[track.id] = .now
        updated.playlists[index].trackAddedAt = dates
        updated.playlists[index].updatedAt = .now
        let shouldDownload = updated.playlists[index].isDownloaded
        commit(updated)
        if shouldDownload { Task { try? await download(track, manual: false) } }
    }

    func removeTrackIDs(_ ids: Set<String>, from playlistID: UUID) {
        guard let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var updated = userState
        updated.playlists[index].trackIDs.removeAll { ids.contains($0) }
        updated.playlists[index].trackAddedAt = (updated.playlists[index].trackAddedAt ?? [:]).filter { !ids.contains($0.key) }
        updated.playlists[index].updatedAt = .now
        commit(updated)
    }

    func moveTracks(in playlistID: UUID, from source: IndexSet, to destination: Int) {
        guard let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        var updated = userState
        updated.playlists[index].trackIDs.move(fromOffsets: source, toOffset: destination)
        updated.playlists[index].sortOrder = .custom
        updated.playlists[index].updatedAt = .now
        commit(updated)
    }

    func setPlaylistDownloaded(_ playlistID: UUID, downloaded: Bool) {
        guard let index = userState.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        guard userState.playlists[index].isDownloaded != downloaded else {
            if downloaded { schedulePendingDownloads() }
            return
        }
        var updated = userState
        updated.playlists[index].isDownloaded = downloaded
        updated.playlists[index].updatedAt = .now
        let trackIDs = updated.playlists[index].trackIDs
        commit(updated)
        if downloaded {
            Task {
                for id in trackIDs {
                    guard let track = catalog.track(id: id) else { continue }
                    try? await download(track, manual: false)
                }
            }
        } else {
            removeDownloadsNoLongerRequested(candidateTrackIDs: Set(trackIDs))
        }
    }

    func setLikedSongsDownloaded(_ downloaded: Bool) {
        if downloaded {
            // An explicit tap retries failed items immediately, not after backoff.
            for id in userState.likedTrackIDs {
                downloadRetryAfter.removeValue(forKey: id)
            }
            let failures = downloadFailuresByTrackID.filter { !userState.likedTrackIDs.contains($0.key) }
            if failures != downloadFailuresByTrackID { downloadFailuresByTrackID = failures }
        }
        guard userState.likedSongsDownloaded != downloaded else {
            if downloaded { schedulePendingDownloads() }
            return
        }
        var updated = userState
        updated.likedSongsDownloaded = downloaded
        updated.likedSongsDownloadedAt = .now
        let tracks = likedTracks
        commit(updated)
        if downloaded {
            schedulePendingDownloads()
        } else {
            removeDownloadsNoLongerRequested(candidateTrackIDs: Set(tracks.map(\.id)))
        }
    }

    func tracks(in playlist: MusicPlaylist) -> [MusicTrack] {
        let tracks = playlist.trackIDs.compactMap { trackByID[$0] }
        switch playlist.sortOrder ?? .custom {
        case .custom:
            return tracks
        case .title:
            return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return tracks.sorted {
                $0.artistNames.joined(separator: ", ").localizedStandardCompare($1.artistNames.joined(separator: ", ")) == .orderedAscending
            }
        case .album:
            return tracks.sorted { $0.albumTitle.localizedStandardCompare($1.albumTitle) == .orderedAscending }
        case .dateAdded:
            let dates = playlist.trackAddedAt ?? [:]
            return tracks.sorted { (dates[$0.id] ?? .distantPast) > (dates[$1.id] ?? .distantPast) }
        }
    }

    func play(_ track: MusicTrack, queue: [MusicTrack]? = nil, source: PlaybackSource? = nil) {
        let resolved = source ?? albumSource(for: track)
        recordRecentContext(resolved)
        queuePlayback(track, queue: queue ?? [track], source: resolved)
    }

    /// Spotify's big green button: starts the collection, or pauses and resumes it
    /// when it is already the one playing.
    func playOrToggle(_ tracks: [MusicTrack], source: PlaybackSource) {
        if let id = source.contextID, nowPlayingContextID == id, player.currentTrack != nil {
            player.togglePlayback()
        } else if let first = tracks.first {
            play(first, queue: tracks, source: source)
        }
    }

    func isPlaying(context id: String?) -> Bool {
        guard let id else { return false }
        return isPlaying && nowPlayingContextID == id
    }

    /// Falls back to the song's own release, the way Spotify labels a song played
    /// from search or a shelf.
    private func albumSource(for track: MusicTrack) -> PlaybackSource {
        guard let album = albumByID[track.albumID] else { return .none }
        return .album(album)
    }

    private func queuePlayback(_ track: MusicTrack, queue: [MusicTrack], source: PlaybackSource,
                               userInitiated: Bool = true, startAt: TimeInterval = 0) {
        playbackTask?.cancel()
        let requestID = UUID()
        playbackRequestID = requestID
        pendingPlaybackTrackID = track.id
        playbackErrorMessage = nil
        player.setPlaybackSource(source)
        if nowPlayingContextID != source.contextID { nowPlayingContextID = source.contextID }
        player.setQueue(queue, currentIndex: queue.firstIndex(of: track) ?? 0)
        playbackTask = Task { [weak self] in
            await self?.loadAndPlay(track, requestID: requestID, userInitiated: userInitiated, startAt: startAt)
        }
    }

    func dismissPlaybackError() {
        playbackErrorMessage = nil
    }

    func playNext(_ track: MusicTrack) {
        player.playNext(track)
        savePlaybackSnapshot()
    }

    func addToQueue(_ track: MusicTrack) {
        player.addToQueue(track)
        savePlaybackSnapshot()
    }

    func playNext(userInitiated: Bool = true) {
        guard let track = player.advanceQueue(by: 1) else { return }
        queuePlayback(track, queue: player.queue, source: player.playbackSource, userInitiated: userInitiated)
    }

    func playPrevious() {
        if player.currentTime > 5 {
            player.seek(to: 0)
            return
        }
        guard let track = player.advanceQueue(by: -1) else { return }
        queuePlayback(track, queue: player.queue, source: player.playbackSource)
    }

    func download(_ track: MusicTrack, manual: Bool = true) async throws {
        _ = try await localAudioURL(for: track, persistent: true)
        if manual {
            manualDownloadTrackIDs.insert(track.id)
            Self.save(manualDownloadTrackIDs, to: Self.manualDownloadsURL)
        }
    }

    func deleteDownload(_ track: MusicTrack) {
        if let task = activeAudioTasks[track.id] {
            task.cancel()
            Task { [weak self] in
                _ = try? await task.value
                self?.removeAudioFiles(for: track)
            }
        } else {
            removeAudioFiles(for: track)
        }
        downloadedTrackIDs.remove(track.id)
        downloadedAudioRevisions.removeValue(forKey: track.id)
        Self.save(downloadedAudioRevisions, to: Self.downloadRevisionsURL)
        downloadProgressByTrackID.removeValue(forKey: track.id)
        downloadFailuresByTrackID.removeValue(forKey: track.id)
        downloadRetryAfter.removeValue(forKey: track.id)
        manualDownloadTrackIDs.remove(track.id)
        Self.save(manualDownloadTrackIDs, to: Self.manualDownloadsURL)
    }

    private func removeAudioFiles(for track: MusicTrack) {
        let url = Self.downloadsDirectory.appendingPathComponent("\(track.id).\(track.fileExtension)")
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.appendingPathExtension("partial"))
    }

    func deleteAllDownloads() {
        pendingDownloadRequestID = UUID()
        needsPendingDownloadPass = false
        pendingDownloadTask?.cancel()
        pendingDownloadTask = nil
        var updatedState = userState
        updatedState.likedSongsDownloaded = false
        updatedState.likedSongsDownloadedAt = .now
        for index in updatedState.playlists.indices { updatedState.playlists[index].isDownloaded = false }
        commit(updatedState)
        let tasks = Array(activeAudioTasks.values)
        tasks.forEach { $0.cancel() }
        Task {
            for task in tasks { _ = try? await task.value }
            let files = (try? FileManager.default.contentsOfDirectory(
                at: Self.downloadsDirectory,
                includingPropertiesForKeys: nil
            )) ?? []
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
        downloadedTrackIDs.removeAll()
        downloadedAudioRevisions.removeAll()
        Self.save(downloadedAudioRevisions, to: Self.downloadRevisionsURL)
        manualDownloadTrackIDs.removeAll()
        Self.save(manualDownloadTrackIDs, to: Self.manualDownloadsURL)
        downloadProgressByTrackID.removeAll()
        downloadFailuresByTrackID.removeAll()
        downloadRetryAfter.removeAll()
    }

    func handleForeground() {
        isForeground = true
        player.handleForeground()
        if let baseURL {
            connect(to: baseURL)
            Task { await refreshIfNeeded() }
        } else { retryConnection() }
    }

    func handleBackground() {
        isForeground = false
        savePlaybackSnapshot()
        player.handleBackground()
    }

    func downloadAlbum(_ album: MusicAlbum) {
        Task {
            for track in catalog.tracks(for: album) {
                try? await download(track)
            }
        }
    }

    func setAlbumDownloaded(_ album: MusicAlbum, downloaded: Bool) {
        let tracks = catalog.tracks(for: album)
        if downloaded {
            Task {
                for track in tracks { try? await download(track) }
            }
        } else {
            let ids = Set(tracks.map(\.id))
            manualDownloadTrackIDs.subtract(ids)
            Self.save(manualDownloadTrackIDs, to: Self.manualDownloadsURL)
            removeDownloadsNoLongerRequested(candidateTrackIDs: ids)
        }
    }

    func artworkData(albumID: String, revision: Int64? = nil) async -> Data? {
        let local = Self.artworkDirectory.appendingPathComponent("\(albumID)-\(revision ?? 0).jpg")
        if let data = await Task.detached(priority: .utility, operation: { try? Data(contentsOf: local) }).value { return data }
        if revision == nil || revision == 0 {
            let legacy = Self.artworkDirectory.appendingPathComponent("\(albumID).jpg")
            if let data = await Task.detached(priority: .utility, operation: { try? Data(contentsOf: legacy) }).value { return data }
        }
        guard let baseURL else { return nil }
        do {
            let url = baseURL.appendingPathComponent("v1/artwork/\(albumID)")
            let (data, response) = try await URLSession.shared.data(from: url)
            try Self.validate(response)
            try await Task.detached(priority: .utility) { try data.write(to: local, options: .atomic) }.value
            return data
        } catch {
            return nil
        }
    }

    func artworkImage(albumID: String, revision: Int64? = nil, maxPixelSize: Int = 1_100) async -> UIImage? {
        let key = Self.artworkCacheKey(albumID: albumID, revision: revision, maxPixelSize: maxPixelSize)
        if let cached = artworkImageCache.object(forKey: key) { return cached }
        guard let data = await artworkData(albumID: albumID, revision: revision) else { return nil }
        guard !Task.isCancelled else { return nil }
        let image = await Task.detached(priority: .utility) {
            prettifyDecodedArtwork(data, maxPixelSize: maxPixelSize)
        }.value
        guard !Task.isCancelled else { return nil }
        if let image {
            artworkImageCache.setObject(image, forKey: key, cost: Self.imageMemoryCost(image))
        }
        return image
    }

    func artistArtworkImage(artist: MusicArtist) async -> UIImage? {
        let revision = artist.artworkRevision ?? 0
        let cacheKey = "artist-\(artist.id)-\(revision)" as NSString
        if let cached = artworkImageCache.object(forKey: cacheKey) { return cached }

        let local = Self.artworkDirectory.appendingPathComponent("artist-\(artist.id)-\(revision).jpg")
        let data: Data?
        if let stored = await Task.detached(priority: .utility, operation: { try? Data(contentsOf: local) }).value {
            data = stored
        } else if let baseURL {
            do {
                let url = baseURL.appendingPathComponent("v1/artist-artwork/\(artist.id)")
                let (downloaded, response) = try await URLSession.shared.data(from: url)
                try Self.validate(response)
                try await Task.detached(priority: .utility) { try downloaded.write(to: local, options: .atomic) }.value
                data = downloaded
            } catch {
                data = nil
            }
        } else {
            data = nil
        }

        guard let data else { return nil }
        let image = await Task.detached(priority: .utility) {
            prettifyDecodedArtwork(data, maxPixelSize: 1_500)
        }.value
        if let image {
            artworkImageCache.setObject(image, forKey: cacheKey, cost: Self.imageMemoryCost(image))
        }
        return image
    }

    func artistAboutArtworkImage(artist: MusicArtist) async -> UIImage? {
        guard let revision = artist.aboutArtworkRevision else { return nil }
        let cacheKey = "artist-about-\(artist.id)-\(revision)" as NSString
        if let cached = artworkImageCache.object(forKey: cacheKey) { return cached }

        let local = Self.artworkDirectory.appendingPathComponent("artist-about-\(artist.id)-\(revision).jpg")
        let data: Data?
        if let stored = await Task.detached(priority: .utility, operation: { try? Data(contentsOf: local) }).value {
            data = stored
        } else if let baseURL {
            do {
                let url = baseURL.appendingPathComponent("v1/artist-about-artwork/\(artist.id)")
                let (downloaded, response) = try await URLSession.shared.data(from: url)
                try Self.validate(response)
                try await Task.detached(priority: .utility) { try downloaded.write(to: local, options: .atomic) }.value
                data = downloaded
            } catch {
                data = nil
            }
        } else {
            data = nil
        }

        guard let data else { return nil }
        let image = await Task.detached(priority: .utility) {
            prettifyDecodedArtwork(data, maxPixelSize: 1_500)
        }.value
        if let image {
            artworkImageCache.setObject(image, forKey: cacheKey, cost: Self.imageMemoryCost(image))
        }
        return image
    }

    func lyrics(for track: MusicTrack) async -> LyricsPayload {
        if let baseURL, let remote = try? await fetchLyrics(trackID: track.id, baseURL: baseURL) {
            let normalized = remote.normalizedForPlayback
            if !normalized.synced.isEmpty || normalized.plain?.prettifyNilIfEmpty != nil {
                Self.save(normalized, to: Self.lyricsDirectory.appendingPathComponent("\(track.id).json"))
                return normalized
            }
        }
        if let cached = Self.load(
            LyricsPayload.self,
            from: Self.lyricsDirectory.appendingPathComponent("\(track.id).json")
        ) {
            return cached.normalizedForPlayback
        }
        if let local = localExistingAudioURL(for: track) {
            return await Task.detached(priority: .utility) {
                guard let metadata = try? AudioMetadataReader.read(from: local) else {
                    return LyricsPayload(plain: nil, synced: [])
                }
                return LyricsPayload(plain: metadata.lyrics, synced: SyncedLyricsParser.parse(metadata.syncedLyrics)).normalizedForPlayback
            }.value
        }
        return LyricsPayload(plain: nil, synced: [])
    }

    private func fetchLyrics(trackID: String, baseURL: URL) async throws -> LyricsPayload {
        do {
            let url = baseURL.appendingPathComponent("v1/lyrics/\(trackID)")
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5))
            try Self.validate(response)
            return try JSONDecoder.prettify.decode(LyricsPayload.self, from: data)
        } catch {
            throw error
        }
    }

    private func loadAndPlay(_ track: MusicTrack, requestID: UUID, userInitiated: Bool,
                             startAt: TimeInterval = 0) async {
        do {
            let url = try await localAudioURL(for: track, persistent: false)
            guard !Task.isCancelled, playbackRequestID == requestID else { return }
            await player.fadeOutForTrackChange()
            guard !Task.isCancelled, playbackRequestID == requestID else { return }
            try player.load(track: track, url: url, autoplay: true, userInitiated: userInitiated, startAt: startAt)
            if !player.isPlaying, !userInitiated {
                pendingPlaybackTrackID = nil
                return
            }
            guard player.isPlaying else { throw PrettifyPhoneError.playbackCouldNotStart }
            pendingPlaybackTrackID = nil
            recentlyPlayedTrackIDs.removeAll { $0 == track.id }
            recentlyPlayedTrackIDs.insert(track.id, at: 0)
            if recentlyPlayedTrackIDs.count > 40 { recentlyPlayedTrackIDs = Array(recentlyPlayedTrackIDs.prefix(40)) }
            UserDefaults.standard.set(recentlyPlayedTrackIDs, forKey: "prettify.recentlyPlayedTrackIDs")
        } catch is CancellationError {
            return
        } catch {
            guard playbackRequestID == requestID else { return }
            pendingPlaybackTrackID = nil
            playbackErrorMessage = error.localizedDescription
        }
    }

    private func localAudioURL(for track: MusicTrack, persistent: Bool) async throws -> URL {
        let persistentURL = Self.downloadsDirectory.appendingPathComponent("\(track.id).\(track.fileExtension)")
        let cachedURL = Self.cacheURL(for: track)
        if persistent, isCurrentDownload(track, at: persistentURL) {
            downloadedTrackIDs.insert(track.id)
            return persistentURL
        }
        if persistent, Self.isValidAudioFile(cachedURL, expectedSize: track.fileSize) {
            try? FileManager.default.removeItem(at: persistentURL)
            try FileManager.default.copyItem(at: cachedURL, to: persistentURL)
            markDownloaded(track)
            return persistentURL
        }
        if !persistent, let existing = localExistingAudioURL(for: track) { return existing }
        guard let baseURL else { throw PrettifyPhoneError.macUnavailable }

        if let active = activeAudioTasks[track.id] {
            let result = try await active.value
            if persistent, result != persistentURL {
                try? FileManager.default.removeItem(at: persistentURL)
                try FileManager.default.copyItem(at: result, to: persistentURL)
                markDownloaded(track)
                return persistentURL
            }
            return result
        }

        downloadingTrackIDs.insert(track.id)
        downloadFailuresByTrackID.removeValue(forKey: track.id)
        downloadRetryAfter.removeValue(forKey: track.id)
        let remote = baseURL.appendingPathComponent("v1/audio/\(track.id)")
        let directory = persistent ? Self.downloadsDirectory : Self.streamCacheDirectory
        let destination = persistent ? persistentURL : directory.appendingPathComponent(cachedURL.lastPathComponent)
        let task = Task<URL, Error> { [weak self] in
            guard let self else { throw CancellationError() }
            async let expectedChecksum = self.fetchAudioChecksum(for: track, from: baseURL)
            for attempt in 0..<2 {
                try Task.checkCancellation()
                let transfer = ResumableAudioTransfer(
                    remoteURL: remote,
                    destinationURL: destination,
                    expectedSize: track.fileSize
                ) { [weak self] progress in
                    Task { @MainActor in self?.downloadProgressByTrackID[track.id] = progress }
                }
                let result: URL
                do {
                    result = try await transfer.start()
                } catch {
                    guard attempt == 0, !(error is CancellationError) else { throw error }
                    try await Task.sleep(for: .milliseconds(250))
                    continue
                }
                let checksum = try await expectedChecksum
                guard track.fileSize.map({ $0 == checksum.byteCount }) ?? true else {
                    throw PrettifyPhoneError.corruptDownload
                }
                let actual = try await Task.detached(priority: .utility) {
                    try AudioIntegrity.checksum(for: result)
                }.value
                if actual == checksum { return result }
                try? FileManager.default.removeItem(at: result)
                if attempt == 1 { throw PrettifyPhoneError.corruptDownload }
            }
            throw PrettifyPhoneError.corruptDownload
        }
        activeAudioTasks[track.id] = task
        do {
            let result = try await task.value
            if persistent { markDownloaded(track) }
            downloadProgressByTrackID[track.id] = 1
            downloadFailuresByTrackID.removeValue(forKey: track.id)
            downloadRetryAfter.removeValue(forKey: track.id)
            activeAudioTasks.removeValue(forKey: track.id)
            downloadingTrackIDs.remove(track.id)
            if !persistent { pruneStreamCache(protecting: result) }
            return result
        } catch {
            activeAudioTasks.removeValue(forKey: track.id)
            downloadingTrackIDs.remove(track.id)
            downloadProgressByTrackID.removeValue(forKey: track.id)
            if !(error is CancellationError) {
                downloadFailuresByTrackID[track.id] = error.localizedDescription
                downloadRetryAfter[track.id] = .now.addingTimeInterval(30)
            }
            throw error
        }
    }

    private func localExistingAudioURL(for track: MusicTrack) -> URL? {
        let persistent = Self.downloadsDirectory.appendingPathComponent("\(track.id).\(track.fileExtension)")
        if isCurrentDownload(track, at: persistent) { return persistent }
        let cached = Self.cacheURL(for: track)
        guard Self.isValidAudioFile(cached, expectedSize: track.fileSize) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: cached.path)
        return cached
    }

    private func fetchAudioChecksum(for track: MusicTrack, from baseURL: URL) async throws -> AudioChecksum {
        let url = baseURL.appendingPathComponent("v1/audio-checksum/\(track.id)")
        let (data, response) = try await URLSession.shared.data(from: url)
        try Self.validate(response)
        return try JSONDecoder.prettify.decode(AudioChecksum.self, from: data)
    }

    private func isCurrentDownload(_ track: MusicTrack, at url: URL) -> Bool {
        // A source file's modification date can change after a metadata edit. It is
        // not evidence that a verified offline copy should be discarded.
        Self.isValidAudioFile(url, expectedSize: track.fileSize)
    }

    private func markDownloaded(_ track: MusicTrack) {
        downloadedTrackIDs.insert(track.id)
        if let revision = track.audioRevision {
            downloadedAudioRevisions[track.id] = revision
            Self.save(downloadedAudioRevisions, to: Self.downloadRevisionsURL)
        }
    }

    private func refreshIfNeeded() async {
        guard let baseURL else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("v1/revision"))
            try Self.validate(response)
            let status = try JSONDecoder.prettify.decode(LibrarySyncStatus.self, from: data)
            let catalogChanged = status.catalogRevision != catalog.revision
            let stateChanged = status.stateRevision != userState.revision
            if catalogChanged || stateChanged {
                await synchronize(catalogChanged: catalogChanged, stateChanged: stateChanged)
            } else {
                connectionState = .online(baseURL.host ?? "Mac")
                schedulePendingDownloads()
            }
        } catch is CancellationError {
            return
        } catch {
            connectionState = catalog.tracks.isEmpty ? .failed(error.localizedDescription) : .offline
        }
    }

    private func fetchDiagnostics() async {
        guard let baseURL else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("v1/diagnostics"))
            try Self.validate(response)
            libraryIssues = try JSONDecoder.prettify.decode([IndexingIssue].self, from: data)
        } catch {
            // Diagnostics are optional and must never make the music library unavailable.
        }
    }

    private func reconcileDownloads(with catalog: MusicCatalog) {
        let tracks = Dictionary(uniqueKeysWithValues: catalog.tracks.map { ($0.id, $0) })
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.downloadsDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        var valid: Set<String> = []
        for file in files {
            let isPartial = file.pathExtension == "partial"
            let candidate = isPartial ? file.deletingPathExtension() : file
            let id = candidate.deletingPathExtension().lastPathComponent
            guard let track = tracks[id] else {
                // Keep orphaned files until an explicit cleanup. An in-progress Mac
                // rescan must not erase a user's offline library.
                continue
            }
            if isPartial {
                if let expected = track.fileSize,
                   let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                   Int64(size) > expected {
                    try? FileManager.default.removeItem(at: file)
                }
            } else if isCurrentDownload(track, at: file) {
                valid.insert(id)
                if downloadedAudioRevisions[id] == nil, let revision = track.audioRevision {
                    downloadedAudioRevisions[id] = revision
                }
            } else {
                // A stale or damaged file is excluded from playback, but is never
                // silently deleted by a catalog refresh.
            }
        }
        downloadedTrackIDs = valid
        downloadedAudioRevisions = downloadedAudioRevisions.filter { valid.contains($0.key) }
        Self.save(downloadedAudioRevisions, to: Self.downloadRevisionsURL)
    }

    private func pruneStreamCache(protecting extra: URL? = nil) {
        cachePruningTask?.cancel()
        let tracks = catalog.tracks
        let protectedNames = Set(activeAudioTasks.keys.compactMap { id in
            trackByID[id].map { Self.cacheURL(for: $0).lastPathComponent }
        })
        let protectedPrefixes = activeAudioTasks.keys.map { "\($0)-" }
        let currentName = player.currentTrack.map { Self.cacheURL(for: $0).lastPathComponent }
        let directory = Self.streamCacheDirectory
        let extraName = extra?.lastPathComponent
        cachePruningTask = Task.detached(priority: .utility) {
            let allowedNames = Set(tracks.map { "\($0.id)-\($0.audioRevision ?? 0).\($0.fileExtension)" })
            let files = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
            )) ?? []
            var candidates: [(url: URL, size: Int64, date: Date)] = []
            var total: Int64 = 0
            for file in files {
                guard !Task.isCancelled else { return }
                // Never remove a partial transfer: a new request may have started
                // after this pruning pass captured its protection snapshot.
                if file.pathExtension == "partial" { continue }
                let name = file.lastPathComponent
                let isProtected = name == currentName || name == extraName
                    || protectedNames.contains(name) || protectedPrefixes.contains { name.hasPrefix($0) }
                if !allowedNames.contains(name), !isProtected {
                    try? FileManager.default.removeItem(at: file)
                    continue
                }
                let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = Int64(values?.fileSize ?? 0)
                total += size
                if !isProtected {
                    candidates.append((file, size, values?.contentModificationDate ?? .distantPast))
                }
            }
            let limit: Int64 = 750 * 1_024 * 1_024
            for candidate in candidates.sorted(by: { $0.date < $1.date }) where total > limit {
                guard !Task.isCancelled else { return }
                try? FileManager.default.removeItem(at: candidate.url)
                total -= candidate.size
            }
        }
    }

    private func removeDownloadsNoLongerRequested(candidateTrackIDs: Set<String>) {
        let stillRequired = Set(userState.playlists.filter(\.isDownloaded).flatMap(\.trackIDs))
            .union(userState.likedSongsDownloaded ? userState.likedTrackIDs : [])
            .union(manualDownloadTrackIDs)
        for id in candidateTrackIDs.subtracting(stillRequired) {
            guard let track = catalog.track(id: id) else { continue }
            deleteDownload(track)
        }
    }

    private func commit(_ state: UserLibraryState) {
        var updated = state
        updated.touch()
        userState = updated
        saveUserState()
        scheduledUploadTask?.cancel()
        scheduledUploadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            try? await self?.uploadState()
        }
    }

    private func saveUserState() {
        let snapshot = userState
        let url = Self.stateURL
        let writer = stateDiskWriter
        Task(priority: .utility) { await writer.save(snapshot, to: url) }
    }

    private func schedulePlaybackSnapshotSave() {
        playbackSaveTask?.cancel()
        playbackSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.savePlaybackSnapshot()
        }
    }

    /// Persists the queue after the user edits it by hand.
    func savePlaybackState() {
        savePlaybackSnapshot()
    }

    private func savePlaybackSnapshot() {
        guard !player.queue.isEmpty else {
            try? FileManager.default.removeItem(at: Self.playbackURL)
            return
        }
        let snapshot = PlaybackSnapshot(
            queueTrackIDs: player.queue.map(\.id),
            queueIndex: player.queueIndex,
            currentTime: player.currentTime,
            isShuffled: player.isShuffled,
            repeatMode: player.repeatMode.rawValue,
            sourceTitle: player.playbackSource.title,
            sourceKind: player.playbackSource.kind.rawValue,
            sourceContextID: player.playbackSource.contextID
        )
        Self.save(snapshot, to: Self.playbackURL)
    }

    private func restorePlaybackSnapshot() {
        guard let snapshot = Self.load(PlaybackSnapshot.self, from: Self.playbackURL) else { return }
        let queue = snapshot.queueTrackIDs.compactMap(catalog.track(id:))
        guard !queue.isEmpty else { return }
        let index = min(max(snapshot.queueIndex, 0), queue.count - 1)
        let track = queue[index]
        let album = catalog.album(id: track.albumID)
        if let title = snapshot.sourceTitle {
            if let kind = snapshot.sourceKind.flatMap(PlaybackSource.Kind.init(rawValue:)) {
                player.setPlaybackSource(PlaybackSource(title: title, kind: kind, contextID: snapshot.sourceContextID))
            } else {
                player.setPlaybackSource(.inferred(title: title, playlistNames: Set(userState.playlists.map(\.name))))
            }
        } else {
            player.setPlaybackSource(album.map(PlaybackSource.album) ?? .none)
        }
        nowPlayingContextID = player.playbackSource.contextID
        player.setQueue(queue, currentIndex: index)
        player.isShuffled = snapshot.isShuffled
        player.repeatMode = RepeatMode(rawValue: snapshot.repeatMode) ?? .off
        guard let local = localExistingAudioURL(for: track) else {
            // The audio is still on the Mac; keep the song on screen and fetch it
            // when the user presses play.
            player.restore(track: track, position: snapshot.currentTime)
            return
        }
        try? player.load(track: track, url: local, autoplay: false, startAt: snapshot.currentTime)
    }

    private func uploadState() async throws {
        guard let baseURL else { return }
        let snapshot = userState
        let body = try await Task.detached(priority: .utility) {
            try JSONEncoder.prettify.encode(snapshot)
        }.value
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/state"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (_, response) = try await URLSession.shared.data(for: request)
        try Self.validate(response, allowed: [204])
    }

    private func schedulePendingDownloads() {
        needsPendingDownloadPass = true
        guard pendingDownloadTask == nil else { return }
        let requestID = UUID()
        pendingDownloadRequestID = requestID
        pendingDownloadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.pendingDownloadRequestID == requestID { self.pendingDownloadTask = nil }
            }
            while self.needsPendingDownloadPass, !Task.isCancelled, self.pendingDownloadRequestID == requestID {
                self.needsPendingDownloadPass = false
                await self.downloadPendingPlaylists()
            }
        }
    }

    private func downloadPendingPlaylists() async {
        switch connectionState {
        case .online, .syncing: break
        case .offline, .failed, .searching: return
        }
        var requestedIDs = requestedDownloadTrackIDs()
        var stateRevision = userState.revision
        for id in requestedIDs.sorted() where !downloadedTrackIDs.contains(id) {
            guard !Task.isCancelled else { return }
            if stateRevision != userState.revision {
                requestedIDs = requestedDownloadTrackIDs()
                stateRevision = userState.revision
            }
            guard requestedIDs.contains(id) else { continue }
            guard (downloadRetryAfter[id] ?? .distantPast) <= .now else { continue }
            guard let track = trackByID[id] else { continue }
            try? await download(track, manual: false)
        }
    }

    private func requestedDownloadTrackIDs() -> Set<String> {
        Set(userState.playlists.filter(\.isDownloaded).flatMap(\.trackIDs))
            .union(userState.likedSongsDownloaded ? userState.likedTrackIDs : [])
            .union(manualDownloadTrackIDs)
    }

    private static func validate(_ response: URLResponse, allowed: Set<Int> = [200]) throws {
        if (response as? HTTPURLResponse)?.statusCode == 409 {
            throw PrettifyPhoneError.stateConflict
        }
        guard let http = response as? HTTPURLResponse, allowed.contains(http.statusCode) else {
            throw PrettifyPhoneError.invalidServerResponse
        }
    }

    private static var applicationSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("prettify", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private static var catalogURL: URL { applicationSupport.appendingPathComponent("catalog.json") }
    private static var stateURL: URL { applicationSupport.appendingPathComponent("state.json") }
    private static var playbackURL: URL { applicationSupport.appendingPathComponent("playback.json") }
    private static var manualDownloadsURL: URL { applicationSupport.appendingPathComponent("manual-downloads.json") }
    private static var downloadRevisionsURL: URL { applicationSupport.appendingPathComponent("download-revisions.json") }
    private static var downloadsDirectory: URL { directory(named: "Downloads", base: applicationSupport) }
    private static var artworkDirectory: URL { directory(named: "Artwork", base: applicationSupport) }
    private static var lyricsDirectory: URL { directory(named: "Lyrics", base: applicationSupport) }
    private static var streamCacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return directory(named: "prettify-streams", base: caches)
    }

    private static func cacheURL(for track: MusicTrack) -> URL {
        streamCacheDirectory.appendingPathComponent("\(track.id)-\(track.audioRevision ?? 0).\(track.fileExtension)")
    }

    private static func directory(named name: String, base: URL) -> URL {
        let url = base.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated private static func directorySize(_ directory: URL) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        return files.reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private static func existingDownloads(in catalog: MusicCatalog) -> Set<String> {
        let tracks = Dictionary(uniqueKeysWithValues: catalog.tracks.map { ($0.id, $0) })
        let files = (try? FileManager.default.contentsOfDirectory(at: downloadsDirectory, includingPropertiesForKeys: nil)) ?? []
        return Set(files.compactMap { file in
            guard file.pathExtension != "partial" else { return nil }
            let id = file.deletingPathExtension().lastPathComponent
            guard let track = tracks[id], isValidAudioFile(file, expectedSize: track.fileSize),
                  file.pathExtension == track.fileExtension else { return nil }
            return id
        })
    }

    private static func isValidAudioFile(_ url: URL, expectedSize: Int64?) -> Bool {
        AudioFileSupport.isValidFile(at: url, expectedSize: expectedSize)
    }

    private static func imageMemoryCost(_ image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 1 * 1_024 * 1_024 }
        return cgImage.width * cgImage.height * 4
    }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.prettify.decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder.prettify.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

private struct PhoneCatalogIndexes: Sendable {
    let tracks: [String: MusicTrack]
    let albums: [String: MusicAlbum]
    let artists: [String: MusicArtist]
    let releasesByArtist: [String: [MusicAlbum]]
    let tracksByArtist: [String: [MusicTrack]]

    init(catalog: MusicCatalog) {
        let trackLookup = Dictionary(uniqueKeysWithValues: catalog.tracks.map { ($0.id, $0) })
        let albumLookup = Dictionary(uniqueKeysWithValues: catalog.albums.map { ($0.id, $0) })
        tracks = trackLookup
        albums = albumLookup
        artists = Dictionary(uniqueKeysWithValues: catalog.artists.map { ($0.id, $0) })
        var releases: [String: [MusicAlbum]] = [:]
        var artistTracks: [String: [MusicTrack]] = [:]
        for artist in catalog.artists {
            let artistReleases = artist.albumIDs.compactMap { albumLookup[$0] }.sorted {
                if $0.year != $1.year { return ($0.year ?? 0) > ($1.year ?? 0) }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            releases[artist.id] = artistReleases
            var seen = Set<String>()
            artistTracks[artist.id] = artistReleases.flatMap(\.trackIDs).compactMap { trackID in
                guard seen.insert(trackID).inserted else { return nil }
                return trackLookup[trackID]
            }
        }
        releasesByArtist = releases
        tracksByArtist = artistTracks
    }
}

private actor UserStateDiskWriter {
    private var latestRevision: Int64 = .min

    func save(_ state: UserLibraryState, to url: URL) {
        guard state.revision >= latestRevision else { return }
        latestRevision = state.revision
        guard let data = try? JSONEncoder.prettify.encode(state) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

private func prettifyDecodedArtwork(_ data: Data, maxPixelSize: Int) -> UIImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
          ] as CFDictionary) else { return nil }
    let decoded = UIImage(cgImage: image)
    return decoded.preparingForDisplay() ?? decoded
}

enum AppTab: Hashable {
    case home
    case search
    case library
}

enum PrettifyPhoneError: LocalizedError {
    case macUnavailable
    case invalidServerResponse
    case corruptDownload
    case stateConflict
    case playbackCouldNotStart

    var errorDescription: String? {
        switch self {
        case .macUnavailable: return "The Mac hosting your library is unavailable."
        case .invalidServerResponse: return "The Mac returned an unexpected response."
        case .corruptDownload: return "The downloaded audio file is incomplete or damaged."
        case .stateConflict: return "Your library changed on another device. It will sync again shortly."
        case .playbackCouldNotStart: return "Playback could not start. Please try again."
        }
    }
}

private final class ResumableAudioTransfer: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let remoteURL: URL
    private let destinationURL: URL
    private let partialURL: URL
    private let expectedSize: Int64?
    private let progress: @Sendable (Double) -> Void
    private let delegateQueue: OperationQueue
    private var session: URLSession?
    private var output: FileHandle?
    private var continuation: CheckedContinuation<URL, Error>?
    private var startingOffset: Int64 = 0
    private var receivedBytes: Int64 = 0
    private var totalBytes: Int64 = 0
    private var responseError: Error?
    private var lastReportedProgress = 0.0
    private var lastProgressReportDate = Date.distantPast

    init(
        remoteURL: URL,
        destinationURL: URL,
        expectedSize: Int64?,
        progress: @escaping @Sendable (Double) -> Void
    ) {
        self.remoteURL = remoteURL
        self.destinationURL = destinationURL
        self.partialURL = destinationURL.appendingPathExtension("partial")
        self.expectedSize = expectedSize
        self.progress = progress
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        self.delegateQueue = queue
        super.init()
    }

    func start() async throws -> URL {
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if !FileManager.default.fileExists(atPath: partialURL.path) {
            FileManager.default.createFile(atPath: partialURL.path, contents: nil)
        }
        startingOffset = Int64((try? partialURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        if let expectedSize, startingOffset > expectedSize {
            try? FileManager.default.removeItem(at: partialURL)
            FileManager.default.createFile(atPath: partialURL.path, contents: nil)
            startingOffset = 0
        }
        if let expectedSize, startingOffset == expectedSize, startingOffset > 4 {
            if AudioFileSupport.isValidFile(at: partialURL, fileExtension: destinationURL.pathExtension, expectedSize: expectedSize) {
                try? FileManager.default.removeItem(at: destinationURL)
                try FileManager.default.moveItem(at: partialURL, to: destinationURL)
                progress(1)
                return destinationURL
            }
            try? FileManager.default.removeItem(at: partialURL)
            FileManager.default.createFile(atPath: partialURL.path, contents: nil)
            startingOffset = 0
        }
        receivedBytes = startingOffset
        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 90
        if startingOffset > 0 { request.setValue("bytes=\(startingOffset)-", forHTTPHeaderField: "Range") }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let configuration = URLSessionConfiguration.default
                configuration.waitsForConnectivity = false
                configuration.timeoutIntervalForResource = 60 * 5
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
                self.session = session
                session.dataTask(with: request).resume()
            }
        } onCancel: {
            self.session?.invalidateAndCancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode) else {
            responseError = PrettifyPhoneError.invalidServerResponse
            completionHandler(.cancel)
            return
        }
        do {
            output = try FileHandle(forWritingTo: partialURL)
            if http.statusCode == 206, startingOffset > 0 {
                try output?.seekToEnd()
            } else {
                try output?.truncate(atOffset: 0)
                startingOffset = 0
                receivedBytes = 0
            }
            totalBytes = Self.totalSize(from: http, startingOffset: startingOffset)
                ?? expectedSize
                ?? max(response.expectedContentLength + startingOffset, 0)
            completionHandler(.allow)
        } catch {
            responseError = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try output?.write(contentsOf: data)
            receivedBytes += Int64(data.count)
            if totalBytes > 0 {
                let fraction = min(max(Double(receivedBytes) / Double(totalBytes), 0), 1)
                let now = Date()
                if fraction >= 1 || (fraction - lastReportedProgress >= 0.02
                    && now.timeIntervalSince(lastProgressReportDate) >= 0.15) {
                    lastReportedProgress = fraction
                    lastProgressReportDate = now
                    progress(fraction)
                }
            }
        } catch {
            responseError = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? output?.close()
        output = nil
        defer {
            self.session?.finishTasksAndInvalidate()
            self.session = nil
            continuation = nil
        }
        if let failure = responseError {
            continuation?.resume(throwing: failure)
            return
        }
        let finalSize = Int64((try? partialURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let requiredSize = expectedSize ?? (totalBytes > 0 ? totalBytes : nil)
        if let error, requiredSize == nil {
            continuation?.resume(throwing: error)
            return
        }
        guard finalSize > 0, requiredSize.map({ $0 == finalSize }) ?? true else {
            continuation?.resume(throwing: error ?? PrettifyPhoneError.corruptDownload)
            return
        }
        guard AudioFileSupport.isValidFile(at: partialURL, fileExtension: destinationURL.pathExtension, expectedSize: requiredSize) else {
            try? FileManager.default.removeItem(at: partialURL)
            continuation?.resume(throwing: PrettifyPhoneError.corruptDownload)
            return
        }
        do {
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: partialURL, to: destinationURL)
            progress(1)
            continuation?.resume(returning: destinationURL)
        } catch {
            continuation?.resume(throwing: error)
        }
    }

    private static func totalSize(from response: HTTPURLResponse, startingOffset: Int64) -> Int64? {
        if let range = response.value(forHTTPHeaderField: "Content-Range"),
           let total = range.split(separator: "/").last.flatMap({ Int64($0) }) {
            return total
        }
        if let length = response.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init) {
            return length + startingOffset
        }
        return nil
    }
}
