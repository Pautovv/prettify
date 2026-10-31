import Foundation
import CryptoKit

struct MusicArtist: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var sortName: String
    var albumIDs: [String]
    var biography: String? = nil
    var artworkRevision: Int64? = nil
    var aboutArtworkRevision: Int64? = nil
    var isVerifiedByPrettify: Bool? = nil
    var monthlyListeners: Int? = nil
    var worldRank: Int? = nil
    var profileDetails: [String]? = nil
    var artistDetails: ArtistProfileDetails? = nil
    var facebookURL: String? = nil
    var instagramURL: String? = nil
    var xURL: String? = nil

    var displayArtistDetails: ArtistProfileDetails {
        artistDetails ?? ArtistProfileDetails(legacy: profileDetails)
    }
}

enum ArtistDetailKind: String, CaseIterable, Identifiable, Sendable {
    case authenticity
    case releases
    case editorialPlaylists
    case concerts
    case claimedProfile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .authenticity: return "Profile authenticity"
        case .releases: return "Release history"
        case .editorialPlaylists: return "Featured playlists"
        case .concerts: return "Concerts"
        case .claimedProfile: return "Artist account"
        }
    }

    var prompt: String {
        switch self {
        case .authenticity: return "Why this artist is verified by prettify…"
        case .releases: return "When they started releasing music and how many releases…"
        case .editorialPlaylists: return "Playlists featuring this artist…"
        case .concerts: return "Recent concerts, venues or upcoming events…"
        case .claimedProfile: return "Information about the artist's claimed profile…"
        }
    }
}

struct ArtistProfileDetails: Codable, Hashable, Sendable {
    var authenticity: String? = nil
    var releases: String? = nil
    var editorialPlaylists: String? = nil
    var concerts: String? = nil
    var claimedProfile: String? = nil

    init() {}

    init(legacy: [String]?) {
        let values = legacy ?? []
        authenticity = values.indices.contains(0) ? values[0] : nil
        releases = values.indices.contains(1) ? values[1] : nil
        editorialPlaylists = values.indices.contains(2) ? values[2] : nil
        concerts = values.indices.contains(3) ? values[3] : nil
        claimedProfile = values.indices.contains(4) ? values[4] : nil
    }

    func text(for kind: ArtistDetailKind) -> String? {
        switch kind {
        case .authenticity: return authenticity
        case .releases: return releases
        case .editorialPlaylists: return editorialPlaylists
        case .concerts: return concerts
        case .claimedProfile: return claimedProfile
        }
    }

    mutating func setText(_ text: String?, for kind: ArtistDetailKind) {
        switch kind {
        case .authenticity: authenticity = text
        case .releases: releases = text
        case .editorialPlaylists: editorialPlaylists = text
        case .concerts: concerts = text
        case .claimedProfile: claimedProfile = text
        }
    }

    var visibleKinds: [ArtistDetailKind] {
        ArtistDetailKind.allCases.filter { text(for: $0)?.prettifyNilIfEmpty != nil }
    }

    func normalized() -> ArtistProfileDetails? {
        var result = self
        for kind in ArtistDetailKind.allCases {
            result.setText(text(for: kind)?.prettifyNilIfEmpty, for: kind)
        }
        return result.visibleKinds.isEmpty ? nil : result
    }
}

enum MusicReleaseType: String, Codable, Hashable, Sendable, CaseIterable {
    case album
    case single
    case ep

    var displayName: String {
        switch self {
        case .album: return "Album"
        case .single: return "Single"
        case .ep: return "EP"
        }
    }
}

struct MusicAlbum: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var artistID: String
    var artistName: String
    var additionalArtistIDs: [String]? = nil
    var releaseType: MusicReleaseType? = nil
    var year: Int?
    var genre: String?
    var artworkTrackID: String?
    var trackIDs: [String]
    var editorialDescription: String? = nil
    var artworkRevision: Int64? = nil
    var copyrightNotice: String? = nil
    var recordingNotice: String? = nil

    var allArtistIDs: [String] {
        [artistID] + (additionalArtistIDs ?? []).filter { $0 != artistID }
    }

    var releaseTypeName: String {
        (releaseType ?? .album).displayName
    }
}

struct MusicTrack: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var artistNames: [String]
    var albumID: String
    var albumTitle: String
    var albumArtist: String
    var year: Int?
    var genre: String?
    var trackNumber: Int
    var discNumber: Int
    var duration: TimeInterval
    var fileExtension: String
    var hasArtwork: Bool
    var hasLyrics: Bool
    var hasSyncedLyrics: Bool
    var fileSize: Int64? = nil
    var audioRevision: Int64? = nil
}

struct AudioChecksum: Codable, Hashable, Sendable {
    var byteCount: Int64
    var sha256: String
}

enum AudioIntegrity {
    static func checksum(for url: URL) throws -> AudioChecksum {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        var count: Int64 = 0
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            digest.update(data: chunk)
            count += Int64(chunk.count)
        }
        let hex = digest.finalize().map { String(format: "%02x", $0) }.joined()
        return AudioChecksum(byteCount: count, sha256: hex)
    }
}

enum MusicPlaylistSort: String, Codable, Hashable, Sendable, CaseIterable {
    case custom
    case title
    case artist
    case album
    case dateAdded

    var displayName: String {
        switch self {
        case .custom: return "Custom order"
        case .title: return "Title"
        case .artist: return "Artist"
        case .album: return "Album"
        case .dateAdded: return "Recently added"
        }
    }
}

struct MusicCatalog: Codable, Hashable, Sendable {
    var revision: Int64
    var generatedAt: Date
    var artists: [MusicArtist]
    var albums: [MusicAlbum]
    var tracks: [MusicTrack]
    var discoveryStories: [DiscoveryStory]? = nil

    static let empty = MusicCatalog(
        revision: 0,
        generatedAt: .distantPast,
        artists: [],
        albums: [],
        tracks: []
    )

    func artist(id: String) -> MusicArtist? {
        artists.first { $0.id == id }
    }

    func album(id: String) -> MusicAlbum? {
        albums.first { $0.id == id }
    }

    func track(id: String) -> MusicTrack? {
        tracks.first { $0.id == id }
    }

    func albums(for artist: MusicArtist) -> [MusicAlbum] {
        let ids = Set(artist.albumIDs)
        return albums.filter { ids.contains($0.id) }
    }

    func tracks(for album: MusicAlbum) -> [MusicTrack] {
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        return album.trackIDs.compactMap { byID[$0] }
    }
}

struct DiscoveryStory: Codable, Identifiable, Hashable, Sendable {
    var id: String = UUID().uuidString
    var title: String
    var albumID: String? = nil
    var imageData: Data? = nil
}

struct LocalProfile: Codable, Hashable, Sendable {
    var nickname: String
    var bio: String
    var avatarData: Data?

    static let initial = LocalProfile(
        nickname: "prettify owner",
        bio: "my music, my rules",
        avatarData: nil
    )
}

struct MusicPlaylist: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var trackIDs: [String]
    var isPinned: Bool
    var isDownloaded: Bool
    var createdAt: Date
    var updatedAt: Date
    var artworkData: Data?
    var headerColorHex: String?
    var trackAddedAt: [String: Date]?
    var sortOrder: MusicPlaylistSort?

    init(
        id: UUID = UUID(),
        name: String,
        trackIDs: [String] = [],
        isPinned: Bool = false,
        isDownloaded: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        artworkData: Data? = nil,
        headerColorHex: String? = nil,
        trackAddedAt: [String: Date]? = nil,
        sortOrder: MusicPlaylistSort? = nil
    ) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
        self.isPinned = isPinned
        self.isDownloaded = isDownloaded
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.artworkData = artworkData
        self.headerColorHex = headerColorHex
        self.trackAddedAt = trackAddedAt
        self.sortOrder = sortOrder
    }
}

struct LibrarySyncStatus: Codable, Hashable, Sendable {
    var catalogRevision: Int64
    var stateRevision: Int64
    var generatedAt: Date
}

struct PlaybackSnapshot: Codable, Hashable, Sendable {
    var queueTrackIDs: [String]
    var queueIndex: Int
    var currentTime: TimeInterval
    var isShuffled: Bool
    var repeatMode: String
    var sourceTitle: String? = nil
    var sourceKind: String? = nil
    var sourceContextID: String? = nil
}

/// Something the user played from — an album, playlist, artist or Liked Songs.
/// Spotify orders Home's grid and the library's "Recents" by these.
struct RecentContext: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable {
        case album, playlist, artist, liked
    }

    var kind: Kind
    var id: String
    var playedAt: Date

    static let likedID = "liked"

    /// Newest first, one entry per context, capped.
    static func recording(_ context: RecentContext, in list: [RecentContext], limit: Int = 60) -> [RecentContext] {
        var updated = list.filter { !($0.kind == context.kind && $0.id == context.id) }
        updated.insert(context, at: 0)
        return Array(updated.prefix(limit))
    }
}

/// Where the current queue came from, shown above the song in the player.
struct PlaybackSource: Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable {
        case album, playlist, artist, song
    }

    var title: String?
    var kind: Kind = .song
    /// Identifies the album, playlist or artist so it can be listed in Recents.
    var contextID: String? = nil

    static let none = PlaybackSource(title: nil, kind: .song)
    static let likedSongs = PlaybackSource(title: "Liked Songs", kind: .playlist, contextID: RecentContext.likedID)

    static func playlist(_ playlist: MusicPlaylist) -> PlaybackSource {
        PlaybackSource(title: playlist.name, kind: .playlist, contextID: playlist.id.uuidString)
    }

    static func album(_ album: MusicAlbum) -> PlaybackSource {
        PlaybackSource(title: album.title, kind: .album, contextID: album.id)
    }

    static func artist(_ artist: MusicArtist) -> PlaybackSource {
        PlaybackSource(title: artist.name, kind: .artist, contextID: artist.id)
    }

    /// The playlist this queue came from, when it is one of the user's own.
    var playlistID: UUID? {
        guard kind == .playlist, let contextID else { return nil }
        return UUID(uuidString: contextID)
    }

    var recentContext: RecentContext? {
        guard let contextID else { return nil }
        let contextKind: RecentContext.Kind
        switch kind {
        case .album: contextKind = .album
        case .artist: contextKind = .artist
        case .playlist: contextKind = contextID == RecentContext.likedID ? .liked : .playlist
        case .song: return nil
        }
        return RecentContext(kind: contextKind, id: contextID, playedAt: .now)
    }

    /// Snapshots written before the source kind was stored only have a title.
    static func inferred(title: String, playlistNames: Set<String>) -> PlaybackSource {
        if title == "Liked Songs" { return .likedSongs }
        return PlaybackSource(title: title, kind: playlistNames.contains(title) ? .playlist : .album)
    }

    /// "PLAYING FROM ALBUM" and friends, matching the label Spotify shows.
    var caption: String? {
        guard title?.prettifyNilIfEmpty != nil else { return nil }
        switch kind {
        case .album: return "PLAYING FROM ALBUM"
        case .playlist: return "PLAYING FROM PLAYLIST"
        case .artist: return "PLAYING FROM ARTIST"
        case .song: return "PLAYING FROM"
        }
    }
}

struct UserLibraryState: Codable, Hashable, Sendable {
    var revision: Int64
    var profile: LocalProfile
    var likedTrackIDs: Set<String>
    var likedSongsDownloaded: Bool
    var playlists: [MusicPlaylist]
    var profileUpdatedAt: Date? = nil
    var likedSongsDownloadedAt: Date? = nil
    var likedTrackChanges: [String: LikedTrackChange]? = nil
    var deletedPlaylistIDs: [UUID: Date]? = nil
    var followedArtistIDs: Set<String>? = nil
    var artistFollowChanges: [String: ArtistFollowChange]? = nil
    var savedAlbumIDs: Set<String>? = nil
    var albumSaveChanges: [String: AlbumSaveChange]? = nil

    static let initial = UserLibraryState(
        revision: 0,
        profile: .initial,
        likedTrackIDs: [],
        likedSongsDownloaded: false,
        playlists: [
            MusicPlaylist(name: "main character", isPinned: true, isDownloaded: true)
        ]
    )

    mutating func touch() {
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        revision = max(revision + 1, now)
    }

    static func merge(_ local: UserLibraryState, _ remote: UserLibraryState) -> UserLibraryState {
        let newer = local.revision >= remote.revision ? local : remote
        var merged = newer

        let localProfileDate = local.profileUpdatedAt ?? .distantPast
        let remoteProfileDate = remote.profileUpdatedAt ?? .distantPast
        merged.profile = localProfileDate == remoteProfileDate ? newer.profile
            : (localProfileDate > remoteProfileDate ? local.profile : remote.profile)
        merged.profileUpdatedAt = max(localProfileDate, remoteProfileDate) == .distantPast
            ? nil : max(localProfileDate, remoteProfileDate)

        let localDownloadDate = local.likedSongsDownloadedAt ?? .distantPast
        let remoteDownloadDate = remote.likedSongsDownloadedAt ?? .distantPast
        merged.likedSongsDownloaded = localDownloadDate == remoteDownloadDate ? newer.likedSongsDownloaded
            : (localDownloadDate > remoteDownloadDate ? local.likedSongsDownloaded : remote.likedSongsDownloaded)
        merged.likedSongsDownloadedAt = max(localDownloadDate, remoteDownloadDate) == .distantPast
            ? nil : max(localDownloadDate, remoteDownloadDate)

        var likedChanges = local.likedTrackChanges ?? [:]
        for (id, change) in remote.likedTrackChanges ?? [:] {
            if (likedChanges[id]?.changedAt ?? .distantPast) < change.changedAt { likedChanges[id] = change }
        }
        var liked = local.likedTrackIDs.union(remote.likedTrackIDs)
        for (id, change) in likedChanges {
            if change.isLiked { liked.insert(id) } else { liked.remove(id) }
        }
        merged.likedTrackIDs = liked
        merged.likedTrackChanges = likedChanges.isEmpty ? nil : likedChanges

        var followChanges = local.artistFollowChanges ?? [:]
        for (id, change) in remote.artistFollowChanges ?? [:] {
            if (followChanges[id]?.changedAt ?? .distantPast) < change.changedAt { followChanges[id] = change }
        }
        var followed = (local.followedArtistIDs ?? []).union(remote.followedArtistIDs ?? [])
        for (id, change) in followChanges {
            if change.isFollowing { followed.insert(id) } else { followed.remove(id) }
        }
        merged.followedArtistIDs = followed.isEmpty ? nil : followed
        merged.artistFollowChanges = followChanges.isEmpty ? nil : followChanges

        var albumChanges = local.albumSaveChanges ?? [:]
        for (id, change) in remote.albumSaveChanges ?? [:] {
            if (albumChanges[id]?.changedAt ?? .distantPast) < change.changedAt { albumChanges[id] = change }
        }
        var savedAlbums = (local.savedAlbumIDs ?? []).union(remote.savedAlbumIDs ?? [])
        for (id, change) in albumChanges {
            if change.isSaved { savedAlbums.insert(id) } else { savedAlbums.remove(id) }
        }
        merged.savedAlbumIDs = savedAlbums.isEmpty ? nil : savedAlbums
        merged.albumSaveChanges = albumChanges.isEmpty ? nil : albumChanges

        var tombstones = local.deletedPlaylistIDs ?? [:]
        for (id, date) in remote.deletedPlaylistIDs ?? [:] {
            tombstones[id] = max(tombstones[id] ?? .distantPast, date)
        }
        var playlists = Dictionary(uniqueKeysWithValues: local.playlists.map { ($0.id, $0) })
        for playlist in remote.playlists {
            if let current = playlists[playlist.id], current.updatedAt > playlist.updatedAt { continue }
            playlists[playlist.id] = playlist
        }
        merged.playlists = playlists.values.filter {
            (tombstones[$0.id] ?? .distantPast) < $0.updatedAt
        }.sorted { $0.createdAt < $1.createdAt }
        merged.deletedPlaylistIDs = tombstones.isEmpty ? nil : tombstones
        return merged
    }
}

struct LikedTrackChange: Codable, Hashable, Sendable {
    var isLiked: Bool
    var changedAt: Date
}

struct ArtistFollowChange: Codable, Hashable, Sendable {
    var isFollowing: Bool
    var changedAt: Date
}

struct AlbumSaveChange: Codable, Hashable, Sendable {
    var isSaved: Bool
    var changedAt: Date
}

struct LyricLine: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(time)-\(text)" }
    let time: TimeInterval
    let text: String
}

struct LyricsPayload: Codable, Hashable, Sendable {
    var plain: String?
    var synced: [LyricLine]

    var normalizedForPlayback: LyricsPayload {
        let timed = synced.isEmpty ? SyncedLyricsParser.parse(plain) : synced
        var seen = Set<String>()
        let lines = timed.filter { $0.time.isFinite && $0.time >= 0 && seen.insert($0.id).inserted }
            .sorted { $0.time < $1.time }
        return LyricsPayload(plain: plain, synced: lines)
    }
}

enum LyricTimeline {
    // The payload is normalized once when loaded; progress updates only do O(log n) work.
    static func activeIndex(in lines: [LyricLine], at time: TimeInterval) -> Int? {
        guard time.isFinite else { return nil }
        var lower = 0
        var upper = lines.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if lines[middle].time <= time + 0.08 { lower = middle + 1 }
            else { upper = middle }
        }
        return lower == 0 ? nil : lower - 1
    }

    static func previewRange(count: Int, activeIndex: Int?, limit: Int = 5) -> Range<Int> {
        let size = min(max(limit, 0), count)
        let start = min(max((activeIndex ?? 0) - 1, 0), max(count - size, 0))
        return start..<(start + size)
    }
}

enum PlaybackCompletionPolicy {
    static func shouldAdvance(isPlaying: Bool, isInterrupted: Bool, position: TimeInterval, duration: TimeInterval) -> Bool {
        isPlaying && !isInterrupted && duration > 0 && position.isFinite && duration.isFinite
            && position >= max(duration - 0.5, 0)
    }
}

enum PlaybackActivationPolicy {
    static func shouldActivate(autoplay: Bool, isInterrupted: Bool, userInitiated: Bool) -> Bool {
        autoplay && (!isInterrupted || userInitiated)
    }
}

enum PlaybackPositionPolicy {
    static func resumeTime(position: TimeInterval, duration: TimeInterval) -> TimeInterval {
        guard position.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return position >= duration - 0.05 ? 0 : max(position, 0)
    }
}

enum PlayerDismissPolicy {
    static func shouldDismiss(startedAtTop: Bool, horizontal: Double, vertical: Double, velocityY: Double) -> Bool {
        startedAtTop && vertical > 120 && vertical > abs(horizontal) * 2.5 && velocityY > 850
    }
}

struct CollectionDownloadProgress {
    enum ButtonAction: Equatable { case requestOrRetry, confirmRemoval, none }
    let totalCount: Int
    let completedCount: Int
    let fraction: Double

    init(trackIDs: [String], downloadedIDs: Set<String>, transferProgress: [String: Double]) {
        totalCount = trackIDs.count
        var completed = 0
        var sum = 0.0
        for id in trackIDs {
            if downloadedIDs.contains(id) {
                completed += 1
                sum += 1
            } else {
                let progress = transferProgress[id] ?? 0
                // A stream-cache transfer at 100% is not a saved offline file yet.
                sum += progress.isFinite ? min(max(progress, 0), 0.99) : 0
            }
        }
        completedCount = completed
        fraction = trackIDs.isEmpty ? 0 : sum / Double(trackIDs.count)
    }

    var isComplete: Bool { totalCount > 0 && completedCount == totalCount }

    func buttonAction(isRequested: Bool) -> ButtonAction {
        guard totalCount > 0 else { return .none }
        return isRequested && isComplete ? .confirmRemoval : .requestOrRetry
    }
}

enum LikedSongsSort: CaseIterable, Sendable {
    case recent, title, artist, album
}

struct LikedSongsSelection: Sendable {
    let tracks: [MusicTrack]
    let visibleTracks: [MusicTrack]
    let genres: [String]

    static func make(catalog: MusicCatalog, state: UserLibraryState, query: String, genre: String?, sort: LikedSongsSort) -> Self {
        let tracks = catalog.tracks.filter { state.likedTrackIDs.contains($0.id) }
        let genres = Array(Set(tracks.compactMap { $0.genre?.prettifyNilIfEmpty })).sorted()
        let needle = query.prettifyNormalized
        let filtered = tracks.enumerated().filter { _, track in
            (genre == nil || track.genre?.prettifyNilIfEmpty == genre) &&
            (needle.isEmpty || [track.title, track.artistNames.joined(separator: " "), track.albumTitle]
                .joined(separator: " ").prettifyNormalized.contains(needle))
        }
        let visible = filtered.sorted { lhs, rhs in
            switch sort {
            case .recent:
                let first = state.likedTrackChanges?[lhs.element.id]?.changedAt ?? .distantPast
                let second = state.likedTrackChanges?[rhs.element.id]?.changedAt ?? .distantPast
                return first == second ? lhs.offset < rhs.offset : first > second
            case .title: return lhs.element.title.localizedStandardCompare(rhs.element.title) == .orderedAscending
            case .artist: return lhs.element.artistNames.joined().localizedStandardCompare(rhs.element.artistNames.joined()) == .orderedAscending
            case .album: return lhs.element.albumTitle.localizedStandardCompare(rhs.element.albumTitle) == .orderedAscending
            }
        }.map(\.element)
        return Self(tracks: tracks, visibleTracks: visible, genres: Array(genres.prefix(8)))
    }
}

enum StableID {
    static func make(_ components: String...) -> String {
        let source = components
            .map { $0.prettifyNormalized }
            .joined(separator: "|")
        let digest = SHA256.hash(data: Data(source.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

extension String {
    var prettifyNormalized: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .lowercased()
    }

    var prettifyNilIfEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var prettifyArtistMatchKey: String {
        prettifyNormalized
            .replacingOccurrences(of: "$", with: "s")
            .replacingOccurrences(of: "&", with: "and")
            .filter { $0.isLetter || $0.isNumber }
    }
}

extension JSONEncoder {
    static var prettify: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(PrettifyDateCoding.fractional.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var prettify: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = PrettifyDateCoding.fractional.date(from: value)
                ?? PrettifyDateCoding.legacy.date(from: value) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(), debugDescription: "Invalid date")
        }
        return decoder
    }
}

private enum PrettifyDateCoding {
    static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    static let legacy = ISO8601DateFormatter()
}
