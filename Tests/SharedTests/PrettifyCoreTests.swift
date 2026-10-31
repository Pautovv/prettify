import XCTest
import AVFAudio
import AudioToolbox
@testable import prettify

final class PrettifyCoreTests: XCTestCase {
    func testRecentContextsKeepOneEntryPerContextNewestFirst() {
        let old = Date(timeIntervalSince1970: 1)
        var list = [
            RecentContext(kind: .album, id: "a", playedAt: old),
            RecentContext(kind: .playlist, id: "p", playedAt: old)
        ]
        list = RecentContext.recording(RecentContext(kind: .album, id: "a", playedAt: .now), in: list)
        XCTAssertEqual(list.map(\.id), ["a", "p"])
        XCTAssertGreaterThan(list[0].playedAt, old)

        // The same id under another kind is a different context.
        list = RecentContext.recording(RecentContext(kind: .artist, id: "a", playedAt: .now), in: list)
        XCTAssertEqual(list.count, 3)

        let capped = (0..<80).reduce(into: [RecentContext]()) { result, index in
            result = RecentContext.recording(RecentContext(kind: .album, id: "\(index)", playedAt: .now), in: result, limit: 60)
        }
        XCTAssertEqual(capped.count, 60)
        XCTAssertEqual(capped.first?.id, "79")
    }

    func testPlaybackSourcesMapToTheContextsSpotifyShowsInRecents() {
        XCTAssertEqual(PlaybackSource.likedSongs.recentContext?.kind, .liked)
        let playlist = MusicPlaylist(name: "night drive")
        XCTAssertEqual(PlaybackSource.playlist(playlist).recentContext?.id, playlist.id.uuidString)
        XCTAssertEqual(PlaybackSource.playlist(playlist).recentContext?.kind, .playlist)
        XCTAssertNil(PlaybackSource.none.recentContext)
        XCTAssertEqual(PlaybackSource.playlist(playlist).caption, "PLAYING FROM PLAYLIST")
    }

    func testOldSnapshotsWithoutAKindAreLabelledCorrectly() {
        XCTAssertEqual(PlaybackSource.inferred(title: "Liked Songs", playlistNames: []).caption, "PLAYING FROM PLAYLIST")
        XCTAssertEqual(PlaybackSource.inferred(title: "pills", playlistNames: ["pills"]).kind, .playlist)
        XCTAssertEqual(PlaybackSource.inferred(title: "TESTING", playlistNames: ["pills"]).kind, .album)
    }

    func testManualPlayRecoversEvenWhenInterruptionEndedNeverArrives() {
        XCTAssertTrue(PlaybackActivationPolicy.shouldActivate(autoplay: true, isInterrupted: true, userInitiated: true))
        XCTAssertTrue(PlaybackActivationPolicy.shouldActivate(autoplay: true, isInterrupted: false, userInitiated: true))
    }

    func testAutomaticPlaybackDoesNotTakeOverAnActiveRecording() {
        XCTAssertFalse(PlaybackActivationPolicy.shouldActivate(autoplay: true, isInterrupted: true, userInitiated: false))
        XCTAssertTrue(PlaybackActivationPolicy.shouldActivate(autoplay: true, isInterrupted: false, userInitiated: false))
        XCTAssertFalse(PlaybackActivationPolicy.shouldActivate(autoplay: false, isInterrupted: false, userInitiated: true))
    }

    func testResumeKeepsPausedPositionButRestartsAFinishedSong() {
        XCTAssertEqual(PlaybackPositionPolicy.resumeTime(position: 42, duration: 180), 42)
        XCTAssertEqual(PlaybackPositionPolicy.resumeTime(position: 180, duration: 180), 0)
        XCTAssertEqual(PlaybackPositionPolicy.resumeTime(position: 200, duration: 180), 0)
        XCTAssertEqual(PlaybackPositionPolicy.resumeTime(position: -3, duration: 180), 0)
        XCTAssertEqual(PlaybackPositionPolicy.resumeTime(position: .nan, duration: 180), 0)
    }

    func testIncompleteRequestedCollectionCanBeRetried() {
        let progress = CollectionDownloadProgress(trackIDs: ["a", "b"], downloadedIDs: ["a"], transferProgress: [:])
        XCTAssertEqual(progress.completedCount, 1)
        XCTAssertEqual(progress.fraction, 0.5)
        XCTAssertFalse(progress.isComplete)
        XCTAssertEqual(progress.buttonAction(isRequested: true), .requestOrRetry)
        XCTAssertEqual(progress.buttonAction(isRequested: false), .requestOrRetry)
    }

    func testStreamCacheCompletionIsNotAnOfflineDownload() {
        let progress = CollectionDownloadProgress(trackIDs: ["a", "b"], downloadedIDs: [], transferProgress: ["a": 1, "b": 1])
        XCTAssertEqual(progress.completedCount, 0)
        XCTAssertLessThan(progress.fraction, 1)
        XCTAssertFalse(progress.isComplete)
        XCTAssertEqual(progress.buttonAction(isRequested: true), .requestOrRetry)
    }

    func testOnlyCompletedCollectionOffersRemovalAndEmptyCollectionDoesNothing() {
        let complete = CollectionDownloadProgress(trackIDs: ["a", "b"], downloadedIDs: ["a", "b"], transferProgress: [:])
        XCTAssertEqual(complete.fraction, 1)
        XCTAssertTrue(complete.isComplete)
        XCTAssertEqual(complete.buttonAction(isRequested: true), .confirmRemoval)
        XCTAssertEqual(complete.buttonAction(isRequested: false), .requestOrRetry)
        let empty = CollectionDownloadProgress(trackIDs: [], downloadedIDs: [], transferProgress: [:])
        XCTAssertEqual(empty.fraction, 0)
        XCTAssertFalse(empty.isComplete)
        XCTAssertEqual(empty.buttonAction(isRequested: true), .none)
    }

    func testInterruptedOrStoppedAudioDoesNotAdvanceQueue() {
        XCTAssertFalse(PlaybackCompletionPolicy.shouldAdvance(isPlaying: false, isInterrupted: true, position: 42, duration: 180))
        XCTAssertFalse(PlaybackCompletionPolicy.shouldAdvance(isPlaying: true, isInterrupted: true, position: 180, duration: 180))
        XCTAssertFalse(PlaybackCompletionPolicy.shouldAdvance(isPlaying: false, isInterrupted: false, position: 180, duration: 180))
        XCTAssertFalse(PlaybackCompletionPolicy.shouldAdvance(isPlaying: true, isInterrupted: false, position: 42, duration: 180))
        XCTAssertTrue(PlaybackCompletionPolicy.shouldAdvance(isPlaying: true, isInterrupted: false, position: 179.9, duration: 180))
        XCTAssertFalse(PlaybackCompletionPolicy.shouldAdvance(isPlaying: true, isInterrupted: false, position: .nan, duration: 180))
    }

    func testPlayerDismissRequiresADeliberateDownwardDragFromTheTop() {
        XCTAssertTrue(PlayerDismissPolicy.shouldDismiss(startedAtTop: true, horizontal: 10, vertical: 150, velocityY: 1_200))
        XCTAssertFalse(PlayerDismissPolicy.shouldDismiss(startedAtTop: false, horizontal: 0, vertical: 250, velocityY: 1_200))
        XCTAssertFalse(PlayerDismissPolicy.shouldDismiss(startedAtTop: true, horizontal: 200, vertical: 150, velocityY: 1_200))
        XCTAssertFalse(PlayerDismissPolicy.shouldDismiss(startedAtTop: true, horizontal: -200, vertical: 150, velocityY: 1_200))
        XCTAssertFalse(PlayerDismissPolicy.shouldDismiss(startedAtTop: true, horizontal: 0, vertical: -250, velocityY: -1_200))
        XCTAssertFalse(PlayerDismissPolicy.shouldDismiss(startedAtTop: true, horizontal: 0, vertical: 60, velocityY: 1_200))
        XCTAssertFalse(PlayerDismissPolicy.shouldDismiss(startedAtTop: true, horizontal: 0, vertical: 250, velocityY: 150))
        XCTAssertFalse(PlayerDismissPolicy.shouldDismiss(startedAtTop: true, horizontal: 0, vertical: 250, velocityY: 0))
    }

    func testLyricsInPlainTagBecomeSynchronizedAndDuplicatesAreRemoved() {
        let payload = LyricsPayload(plain: "[00:01.00]Первая 🎵\n[00:02.00]Вторая\n[00:02.00]Вторая", synced: []).normalizedForPlayback
        XCTAssertEqual(payload.synced.map(\.text), ["Первая 🎵", "Вторая"])
        XCTAssertNil(LyricTimeline.activeIndex(in: payload.synced, at: 0))
        XCTAssertEqual(LyricTimeline.activeIndex(in: payload.synced, at: 1.1), 0)
        XCTAssertEqual(LyricTimeline.activeIndex(in: payload.synced, at: 9), 1)
        XCTAssertEqual(LyricTimeline.activeIndex(in: payload.synced, at: 1.2), 0) // seek backwards
        let plain = LyricsPayload(plain: "No timestamps here", synced: []).normalizedForPlayback
        XCTAssertTrue(plain.synced.isEmpty)
        XCTAssertEqual(plain.plain, "No timestamps here")
    }

    func testLyricPreviewFollowsCurrentLineRatherThanTheBeginning() {
        let lines = (0..<100).map { LyricLine(time: Double($0) * 3, text: "Line \($0)") }
        let active = LyricTimeline.activeIndex(in: lines, at: 151)
        XCTAssertEqual(active, 50)
        XCTAssertEqual(LyricTimeline.previewRange(count: lines.count, activeIndex: active), 49..<54)
        XCTAssertEqual(LyricTimeline.previewRange(count: lines.count, activeIndex: active, limit: 3), 49..<52)
        XCTAssertEqual(LyricTimeline.previewRange(count: lines.count, activeIndex: 99, limit: 3), 97..<100)
        XCTAssertEqual(LyricTimeline.previewRange(count: lines.count, activeIndex: 99), 95..<100)
        XCTAssertEqual(LyricTimeline.previewRange(count: 0, activeIndex: nil), 0..<0)
        XCTAssertEqual(LyricTimeline.previewRange(count: 2, activeIndex: 1), 0..<2)
    }

    func testLyricsNormalizeUnsortedInvalidAndDuplicateLines() {
        let payload = LyricsPayload(plain: nil, synced: [
            LyricLine(time: 3, text: "Third"), LyricLine(time: .nan, text: "Invalid"),
            LyricLine(time: 1, text: "First"), LyricLine(time: 1, text: "First"),
            LyricLine(time: -1, text: "Invalid")
        ]).normalizedForPlayback
        XCTAssertEqual(payload.synced.map(\.time), [1, 3])
    }

    func testLargeLikedSelectionKeepsStableOrderAndFilters() {
        var catalog = MusicCatalog.empty
        catalog.tracks = (0..<5_000).map { index in
            MusicTrack(id: "t\(index)", title: "Song \(index)", artistNames: ["Artist"], albumID: "album",
                albumTitle: "Album", albumArtist: "Artist", year: 2026, genre: index.isMultiple(of: 2) ? "Rap" : "Pop",
                trackNumber: index + 1, discNumber: 1, duration: 180, fileExtension: "mp3",
                hasArtwork: false, hasLyrics: false, hasSyncedLyrics: false)
        }
        var state = UserLibraryState.initial
        state.likedTrackIDs = Set(catalog.tracks.prefix(4_000).map(\.id))
        state.likedTrackChanges = ["t42": LikedTrackChange(isLiked: true, changedAt: Date())]
        let snapshot = LikedSongsSelection.make(catalog: catalog, state: state, query: "", genre: nil, sort: .recent)
        XCTAssertEqual(snapshot.tracks.count, 4_000)
        XCTAssertEqual(snapshot.visibleTracks.first?.id, "t42")
        XCTAssertEqual(Array(snapshot.visibleTracks.dropFirst().prefix(2)).map(\.id), ["t0", "t1"])
        XCTAssertEqual(snapshot.genres, ["Pop", "Rap"])
        let filtered = LikedSongsSelection.make(catalog: catalog, state: state, query: "Song 42", genre: "Rap", sort: .title)
        XCTAssertEqual(filtered.visibleTracks.first?.id, "t42")
        XCTAssertTrue(filtered.visibleTracks.allSatisfy { $0.genre == "Rap" && $0.title.contains("Song 42") })
    }

    func testAudioValidationUsesTheFilesActualFormat() throws {
        let mp3 = Data([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0])
        XCTAssertTrue(AudioFileSupport.hasValidHeader(mp3, fileExtension: "MP3"))
        XCTAssertTrue(AudioFileSupport.hasValidHeader(Data([0xff, 0xfb, 0x90, 0]), fileExtension: "mp3"))
        XCTAssertFalse(AudioFileSupport.hasValidHeader(mp3, fileExtension: "flac"))
        XCTAssertFalse(AudioFileSupport.hasValidHeader(Data("garbage".utf8), fileExtension: "mp3"))
        XCTAssertFalse(AudioFileSupport.hasValidHeader(Data([0xff, 0xf1, 0x50, 0]), fileExtension: "mp3"))

        let partial = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: partial) }
        try mp3.write(to: partial)
        XCTAssertTrue(AudioFileSupport.isValidFile(at: partial, fileExtension: "mp3", expectedSize: Int64(mp3.count)))
        XCTAssertFalse(AudioFileSupport.isValidFile(at: partial, fileExtension: "mp3", expectedSize: 999))
        XCTAssertFalse(AudioFileSupport.isValidFile(at: partial, fileExtension: "flac"))
    }

    func testNativeWAVAndAACFilesAreIndexedAndReadable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("prettify-formats-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Example Artist/Example Album", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for ext in ["wav", "m4a"] {
            let url = folder.appendingPathComponent("Example \(ext).\(ext)")
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
            let settings: [String: Any] = ext == "m4a"
                ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                   AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000]
                : format.settings
            do {
                let output = try AVAudioFile(forWriting: url, settings: settings)
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 4_410))
                buffer.frameLength = 4_410
                buffer.floatChannelData?[0].initialize(repeating: 0, count: 4_410)
                try output.write(from: buffer)
            }
            let metadata = try AudioMetadataReader.read(from: url)
            XCTAssertGreaterThan(metadata.duration, 0)
            XCTAssertTrue(AudioFileSupport.isValidFile(at: url))
        }
        let indexed = try LibraryIndexer.scan(root: root)
        XCTAssertTrue(indexed.issues.isEmpty, "\(indexed.issues)")
        XCTAssertEqual(indexed.catalog.tracks.count, 2)
        XCTAssertEqual(Set(indexed.catalog.tracks.map(\.fileExtension)), ["wav", "m4a"])
        XCTAssertEqual(indexed.catalog.artists.first?.name, "Example Artist")
        XCTAssertEqual(indexed.catalog.albums.first?.title, "Example Album")
    }

    func testReleaseRightsReadFromTags() {
        let metadata = FLACMetadata(tags: [
            "copyright": ["© 2015 Example Records"],
            "phonographiccopyright": ["℗ 2015 Example Recordings"]
        ])
        XCTAssertEqual(metadata.copyrightNotice, "© 2015 Example Records")
        XCTAssertEqual(metadata.recordingNotice, "℗ 2015 Example Recordings")
    }

    func testLegacyAlbumDecodesWithoutReleaseRights() throws {
        let source = Data(#"{"id":"album","title":"Release","artistID":"artist","artistName":"Artist","trackIDs":[]}"#.utf8)
        let album = try JSONDecoder().decode(MusicAlbum.self, from: source)
        XCTAssertNil(album.copyrightNotice)
        XCTAssertNil(album.recordingNotice)
    }

    func testLegacyArtistDecodesWithoutProfileFields() throws {
        let source = Data(#"{"id":"artist","name":"Artist","sortName":"Artist","albumIDs":[]}"#.utf8)
        let artist = try JSONDecoder().decode(MusicArtist.self, from: source)
        XCTAssertNil(artist.aboutArtworkRevision)
        XCTAssertNil(artist.monthlyListeners)
        XCTAssertNil(artist.profileDetails)
        XCTAssertNil(artist.artistDetails)
    }

    func testArtistDetailsKeepSpacesAndHideEmptyFacts() throws {
        var details = ArtistProfileDetails()
        details.setText("  Featured in Today’s Top Hits and RapCaviar  ", for: .editorialPlaylists)
        details.setText("   ", for: .concerts)
        let normalized = try XCTUnwrap(details.normalized())
        XCTAssertEqual(normalized.text(for: .editorialPlaylists), "Featured in Today’s Top Hits and RapCaviar")
        XCTAssertEqual(normalized.visibleKinds, [.editorialPlaylists])
        XCTAssertNil(normalized.text(for: .concerts))
        XCTAssertEqual(try JSONDecoder().decode(ArtistProfileDetails.self, from: JSONEncoder().encode(normalized)), normalized)
    }

    func testLegacyArtistFactsMapToFixedRows() {
        let details = ArtistProfileDetails(legacy: ["Verified", "Releasing since 2011"])
        XCTAssertEqual(details.text(for: .authenticity), "Verified")
        XCTAssertEqual(details.text(for: .releases), "Releasing since 2011")
        XCTAssertEqual(details.visibleKinds, [.authenticity, .releases])
    }

    func testArtistFollowMergeKeepsLatestChoice() {
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        let later = earlier.addingTimeInterval(1)
        var local = UserLibraryState.initial
        local.followedArtistIDs = ["artist"]
        local.artistFollowChanges = ["artist": ArtistFollowChange(isFollowing: true, changedAt: earlier)]

        var remote = UserLibraryState.initial
        remote.artistFollowChanges = ["artist": ArtistFollowChange(isFollowing: false, changedAt: later)]

        let merged = UserLibraryState.merge(local, remote)
        XCTAssertFalse(merged.followedArtistIDs?.contains("artist") ?? false)
        XCTAssertEqual(merged.artistFollowChanges?["artist"]?.changedAt, later)
    }

    func testSavedAlbumMergeKeepsLatestRemoval() {
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        let later = earlier.addingTimeInterval(1)
        var local = UserLibraryState.initial
        local.savedAlbumIDs = ["album"]
        local.albumSaveChanges = ["album": AlbumSaveChange(isSaved: true, changedAt: earlier)]

        var remote = UserLibraryState.initial
        remote.albumSaveChanges = ["album": AlbumSaveChange(isSaved: false, changedAt: later)]

        let merged = UserLibraryState.merge(local, remote)
        XCTAssertFalse(merged.savedAlbumIDs?.contains("album") ?? false)
        XCTAssertEqual(merged.albumSaveChanges?["album"]?.changedAt, later)
    }

    func testAudioChecksumReadsEntireFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        let checksum = try AudioIntegrity.checksum(for: url)
        XCTAssertEqual(checksum.byteCount, 3)
        XCTAssertEqual(checksum.sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testSyncedLyricsParserSupportsHundredths() {
        let source = "[00:01.25]First line\n[01:02.5]Second line"
        let lines = SyncedLyricsParser.parse(source)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].time, 1.25, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 62.5, accuracy: 0.001)
    }

    func testStableIDsIgnoreCaseAndWhitespace() {
        XCTAssertEqual(
            StableID.make("Artist", "  Sayso   Says "),
            StableID.make("artist", "sayso says")
        )
    }

    func testUserStateRevisionAlwaysMovesForward() {
        var state = UserLibraryState.initial
        state.revision = Int64.max - 10
        let previous = state.revision
        state.touch()
        XCTAssertGreaterThan(state.revision, previous)
    }

    func testPlaylistCoverMergePreservesOfflineSelection() throws {
        let id = UUID()
        let before = Date(timeIntervalSince1970: 1_700_000_000.125)
        var local = UserLibraryState.initial
        local.playlists = [MusicPlaylist(id: id, name: "Mix", isDownloaded: true, updatedAt: before)]
        local.touch()

        var remote = local
        remote.playlists[0].artworkData = Data([1, 2, 3])
        remote.playlists[0].headerColorHex = "E82D48"
        remote.playlists[0].updatedAt = before.addingTimeInterval(0.2)
        remote.touch()

        let transmitted = try JSONDecoder.prettify.decode(
            UserLibraryState.self,
            from: JSONEncoder.prettify.encode(remote)
        )
        let merged = UserLibraryState.merge(local, transmitted)
        XCTAssertTrue(merged.playlists[0].isDownloaded)
        XCTAssertEqual(merged.playlists[0].artworkData, Data([1, 2, 3]))
        XCTAssertEqual(merged.playlists[0].headerColorHex, "E82D48")
    }

    func testDateCodingKeepsRapidPlaylistEditsOrdered() throws {
        let earlier = Date(timeIntervalSince1970: 1_700_000_000.125)
        let later = earlier.addingTimeInterval(0.2)
        let encoded = try JSONEncoder.prettify.encode([earlier, later])
        let decoded = try JSONDecoder.prettify.decode([Date].self, from: encoded)
        XCTAssertLessThan(decoded[0], decoded[1])
    }

    func testCollaborativeArtistCreditsSplitOnlyOnCommas() {
        XCTAssertEqual(
            LibraryIndexer.resolveAlbumArtistCredits(
                albumArtist: "21 Savage, Offset, Metro Boomin",
                trackArtists: ["21 Savage", "Offset", "Metro Boomin"]
            ),
            ["21 Savage", "Offset", "Metro Boomin"]
        )
        XCTAssertEqual(
            LibraryIndexer.resolveAlbumArtistCredits(albumArtist: "Ayo & Teo", trackArtists: ["Ayo & Teo"]),
            ["Ayo & Teo"]
        )
        XCTAssertEqual(
            LibraryIndexer.resolveAlbumArtistCredits(
                albumArtist: "Tyler, The Creator",
                trackArtists: ["Tyler, The Creator"]
            ),
            ["Tyler, The Creator"]
        )
    }

    func testArtistCreditSplitRemovesDuplicatesWithoutChangingOrder() {
        XCTAssertEqual(
            LibraryIndexer.splitArtistCredits(["Che, che", "slayr"]),
            ["Che", "slayr"]
        )
    }

    func testLooseTracksBecomeSeparateSingleReleases() {
        XCTAssertEqual(
            LibraryIndexer.releaseTitle(
                trackTitle: "Hi Bich",
                taggedAlbumTitle: "15",
                isLooseSingle: true
            ),
            "Hi Bich"
        )
        XCTAssertEqual(
            LibraryIndexer.releaseTitle(
                trackTitle: "Gucci Flip Flops (feat. Lil Yachty)",
                taggedAlbumTitle: "15",
                isLooseSingle: true
            ),
            "Gucci Flip Flops (feat. Lil Yachty)"
        )
        XCTAssertEqual(
            LibraryIndexer.releaseTitle(
                trackTitle: "Track One",
                taggedAlbumTitle: "Real Album",
                isLooseSingle: false
            ),
            "Real Album"
        )
    }

    func testSavedAlbumEditsFollowFolderBasedReleaseGrouping() {
        let artistID = "artist-bhad-bhabie"
        let legacyAlbumID = "legacy-album-15"
        let singleAlbumID = "single-hi-bich"
        let trackID = "track-hi-bich"

        let scannedTrack = MusicTrack(
            id: trackID,
            title: "Hi Bich",
            artistNames: ["Bhad Bhabie"],
            albumID: singleAlbumID,
            albumTitle: "Hi Bich",
            albumArtist: "Bhad Bhabie",
            year: 2018,
            genre: "Rap/Hip Hop",
            trackNumber: 1,
            discNumber: 1,
            duration: 134,
            fileExtension: "flac",
            hasArtwork: true,
            hasLyrics: false,
            hasSyncedLyrics: false
        )
        let single = MusicAlbum(
            id: singleAlbumID,
            title: "Hi Bich",
            artistID: artistID,
            artistName: "Bhad Bhabie",
            releaseType: .single,
            year: 2018,
            genre: "Rap/Hip Hop",
            artworkTrackID: trackID,
            trackIDs: [trackID]
        )
        let scanned = IndexedLibrary(
            catalog: MusicCatalog(
                revision: 1,
                generatedAt: .now,
                artists: [MusicArtist(
                    id: artistID,
                    name: "Bhad Bhabie",
                    sortName: "Bhad Bhabie",
                    albumIDs: [singleAlbumID]
                )],
                albums: [single],
                tracks: [scannedTrack]
            ),
            fileByTrackID: [trackID: URL(fileURLWithPath: "/musicc/Bhad Bhabie/Hi Bich.flac")],
            issues: [],
            customAlbumArtwork: [:],
            customArtistArtwork: [:],
            customLyrics: [:]
        )

        var legacyTrack = scannedTrack
        legacyTrack.albumID = legacyAlbumID
        legacyTrack.albumTitle = "15"
        let legacyAlbum = MusicAlbum(
            id: legacyAlbumID,
            title: "15",
            artistID: artistID,
            artistName: "Bhad Bhabie",
            releaseType: .album,
            year: 2018,
            genre: "Rap/Hip Hop",
            artworkTrackID: trackID,
            trackIDs: [trackID]
        )
        var edits = MacLibraryEdits()
        edits.albums[legacyAlbumID] = legacyAlbum
        edits.tracks[trackID] = legacyTrack
        edits.albumArtwork[legacyAlbumID] = Data([1, 2, 3])

        let rebased = edits.rebased(to: scanned)
        XCTAssertNil(rebased.albums[legacyAlbumID])
        XCTAssertNil(rebased.albumArtwork[legacyAlbumID])
        XCTAssertEqual(rebased.tracks[trackID]?.albumID, singleAlbumID)
        XCTAssertEqual(rebased.tracks[trackID]?.albumTitle, "Hi Bich")

        let applied = rebased.applying(to: scanned)
        XCTAssertNil(applied.catalog.album(id: legacyAlbumID))
        XCTAssertEqual(applied.catalog.album(id: singleAlbumID)?.trackIDs, [trackID])
        XCTAssertEqual(applied.catalog.track(id: trackID)?.albumID, singleAlbumID)
    }

    func testSyncedLyricsRoundTripPreservesTimesAndText() {
        let original = [
            LyricLine(time: 1.25, text: "First line"),
            LyricLine(time: 62.5, text: "Second line")
        ]
        let reparsed = SyncedLyricsParser.parse(SyncedLyricsParser.render(original))
        XCTAssertEqual(reparsed, original)
    }

    func testManualTrackMoveSurvivesFolderRescan() {
        let trackID = "track"
        let artistID = "artist"
        let scannedAlbumID = "album-on-disk"
        let customAlbumID = "album-in-studio"
        let track = MusicTrack(
            id: trackID, title: "Song", artistNames: ["Artist"], albumID: scannedAlbumID,
            albumTitle: "Disk Album", albumArtist: "Artist", year: 2026, genre: nil,
            trackNumber: 1, discNumber: 1, duration: 180, fileExtension: "flac",
            hasArtwork: false, hasLyrics: false, hasSyncedLyrics: false,
            fileSize: 200, audioRevision: 2
        )
        let diskAlbum = MusicAlbum(
            id: scannedAlbumID, title: "Disk Album", artistID: artistID, artistName: "Artist",
            trackIDs: [trackID]
        )
        let customAlbum = MusicAlbum(
            id: customAlbumID, title: "Studio Album", artistID: artistID, artistName: "Artist",
            trackIDs: [trackID]
        )
        let scanned = IndexedLibrary(
            catalog: MusicCatalog(
                revision: 1, generatedAt: .now,
                artists: [MusicArtist(id: artistID, name: "Artist", sortName: "Artist", albumIDs: [scannedAlbumID])],
                albums: [diskAlbum], tracks: [track]
            ),
            fileByTrackID: [:], issues: [], customAlbumArtwork: [:], customArtistArtwork: [:], customLyrics: [:]
        )
        var moved = track
        moved.albumID = customAlbumID
        moved.albumTitle = customAlbum.title
        moved.fileSize = 100
        moved.audioRevision = 1
        var edits = MacLibraryEdits()
        edits.albums[customAlbumID] = customAlbum
        edits.tracks[trackID] = moved
        edits.manualTrackAlbumIDs = [trackID]

        let rebased = edits.rebased(to: scanned)
        XCTAssertEqual(rebased.tracks[trackID]?.albumID, customAlbumID)
        XCTAssertEqual(rebased.tracks[trackID]?.fileSize, 200)
        XCTAssertEqual(rebased.tracks[trackID]?.audioRevision, 2)
        XCTAssertEqual(rebased.applying(to: scanned).catalog.track(id: trackID)?.albumID, customAlbumID)
    }

    func testStateMergeKeepsIndependentEditsAndPlaylistDeletion() {
        let now = Date()
        let playlist = MusicPlaylist(
            name: "To delete", createdAt: now.addingTimeInterval(-100),
            updatedAt: now.addingTimeInterval(-100)
        )
        var base = UserLibraryState.initial
        base.playlists = [playlist]
        base.revision = 100

        var phone = base
        phone.likedTrackIDs.insert("song")
        phone.likedTrackChanges = ["song": LikedTrackChange(isLiked: true, changedAt: now)]
        phone.revision = 101

        var mac = base
        mac.playlists = []
        mac.deletedPlaylistIDs = [playlist.id: now.addingTimeInterval(1)]
        mac.revision = 102

        let merged = UserLibraryState.merge(phone, mac)
        XCTAssertTrue(merged.likedTrackIDs.contains("song"))
        XCTAssertFalse(merged.playlists.contains { $0.id == playlist.id })
    }

    func testMergedArtistRedirectsNewScannedReleases() {
        let target = MusicArtist(id: "target", name: "A$AP Rocky", sortName: "A$AP Rocky", albumIDs: [])
        let source = MusicArtist(id: "source", name: "ASAP Rocky", sortName: "ASAP Rocky", albumIDs: ["album"])
        let album = MusicAlbum(id: "album", title: "New Single", artistID: source.id, artistName: source.name, trackIDs: ["track"])
        let track = MusicTrack(
            id: "track", title: "New Single", artistNames: [source.name], albumID: album.id,
            albumTitle: album.title, albumArtist: source.name, year: 2026, genre: nil,
            trackNumber: 1, discNumber: 1, duration: 120, fileExtension: "flac",
            hasArtwork: false, hasLyrics: false, hasSyncedLyrics: false
        )
        let scanned = IndexedLibrary(
            catalog: MusicCatalog(revision: 1, generatedAt: .now, artists: [target, source], albums: [album], tracks: [track]),
            fileByTrackID: [:], issues: [], customAlbumArtwork: [:], customArtistArtwork: [:], customLyrics: [:]
        )
        var edits = MacLibraryEdits()
        edits.removedArtistIDs = [source.id]
        edits.artistRedirects = [source.id: target.id]

        let result = edits.applying(to: scanned).catalog
        XCTAssertNil(result.artist(id: source.id))
        XCTAssertEqual(result.album(id: album.id)?.artistID, target.id)
        XCTAssertEqual(result.track(id: track.id)?.artistNames, [target.name])
    }
}

final class LibraryCustomizationTests: XCTestCase {
    private func library(albumTitle: String = "Original", artistName: String = "Original Artist") -> IndexedLibrary {
        let track = MusicTrack(id: "t1", title: "Song", artistNames: [artistName], albumID: "a1",
            albumTitle: albumTitle, albumArtist: artistName, year: 2020, genre: "Rap", trackNumber: 1,
            discNumber: 1, duration: 120, fileExtension: "flac", hasArtwork: true, hasLyrics: false,
            hasSyncedLyrics: false)
        let newTrack = MusicTrack(id: "t2", title: "Added later", artistNames: [artistName], albumID: "a1",
            albumTitle: albumTitle, albumArtist: artistName, year: 2020, genre: "Rap", trackNumber: 2,
            discNumber: 1, duration: 100, fileExtension: "flac", hasArtwork: true, hasLyrics: false,
            hasSyncedLyrics: false)
        return IndexedLibrary(
            catalog: MusicCatalog(
                revision: 1, generatedAt: .now,
                artists: [MusicArtist(id: "ar1", name: artistName, sortName: artistName, albumIDs: ["a1"])],
                albums: [MusicAlbum(id: "a1", title: albumTitle, artistID: "ar1", artistName: artistName,
                                    releaseType: .album, year: 2020, genre: "Rap", artworkTrackID: "t1",
                                    trackIDs: ["t1", "t2"])],
                tracks: [track, newTrack]
            ),
            fileByTrackID: [:], issues: [], customAlbumArtwork: [:], customArtistArtwork: [:], customLyrics: [:]
        )
    }

    func testAlbumRenameSurvivesARescanOnEverySong() {
        let scanned = library()
        var edits = MacLibraryEdits()
        var album = scanned.catalog.albums[0]
        album.title = "Renamed"
        edits.albums["a1"] = album
        var track = scanned.catalog.tracks[0]
        track.albumTitle = "Renamed"
        edits.tracks["t1"] = track

        // The rescan restores the tag's album title on the song...
        let applied = edits.rebased(to: scanned).applying(to: scanned)
        // ...but the published catalog follows the release, for edited and untouched songs.
        XCTAssertEqual(applied.catalog.album(id: "a1")?.title, "Renamed")
        XCTAssertEqual(applied.catalog.track(id: "t1")?.albumTitle, "Renamed")
        XCTAssertEqual(applied.catalog.track(id: "t2")?.albumTitle, "Renamed")
    }

    func testArtistRenameReachesSongsAddedLater() {
        let scanned = library()
        var edits = MacLibraryEdits()
        var artist = scanned.catalog.artists[0]
        artist.name = "New Name"
        edits.artists["ar1"] = artist

        let applied = edits.rebased(to: scanned).applying(to: scanned)
        XCTAssertEqual(applied.catalog.artist(id: "ar1")?.name, "New Name")
        XCTAssertEqual(applied.catalog.track(id: "t2")?.artistNames, ["New Name"], "a song the user never edited")
    }

    func testTrackTitleAndLyricsEditsSurviveARescan() {
        let scanned = library()
        var edits = MacLibraryEdits()
        var track = scanned.catalog.tracks[0]
        track.title = "Better title"
        track.artistNames = ["Original Artist", "Guest"]
        edits.tracks["t1"] = track
        edits.lyricOverrides = ["t1": LyricsPayload(plain: "Hello", synced: [])]

        let applied = edits.rebased(to: scanned).applying(to: scanned)
        XCTAssertEqual(applied.catalog.track(id: "t1")?.title, "Better title")
        XCTAssertEqual(applied.catalog.track(id: "t1")?.artistNames, ["Original Artist", "Guest"])
        XCTAssertEqual(applied.lyrics(for: "t1").plain, "Hello")
    }

    func testCustomCoversReplaceTheFileArtwork() {
        let scanned = library()
        var edits = MacLibraryEdits()
        edits.albumArtwork["a1"] = Data([9, 9, 9])
        edits.artistArtwork["ar1"] = Data([7])

        let applied = edits.rebased(to: scanned).applying(to: scanned)
        XCTAssertEqual(applied.artwork(for: "a1"), Data([9, 9, 9]))
        XCTAssertEqual(applied.artistArtwork(for: "ar1"), Data([7]))
    }
}
