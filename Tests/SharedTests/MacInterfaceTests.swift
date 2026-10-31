import XCTest
@testable import prettify

/// The logic behind the Mac window: edit drafts, history, table columns and shelves.
@MainActor
final class MacInterfaceTests: XCTestCase {
    private func album(_ id: String, title: String, year: Int?, genre: String? = nil, revision: Int64? = nil) -> MusicAlbum {
        MusicAlbum(id: id, title: title, artistID: "artist", artistName: "Artist", year: year, genre: genre,
                   artworkTrackID: nil, trackIDs: ["\(id)-1"], artworkRevision: revision)
    }

    private func track(_ id: String, album: String, addedAt: Int64) -> MusicTrack {
        MusicTrack(id: id, title: id, artistNames: ["Artist"], albumID: album, albumTitle: album, albumArtist: "Artist",
                   year: nil, genre: nil, trackNumber: 1, discNumber: 1, duration: 120, fileExtension: "flac",
                   hasArtwork: true, hasLyrics: false, hasSyncedLyrics: false, audioRevision: addedAt)
    }

    func testTypedTitleSurvivesACoverChangeMadeOnThePage() {
        let fields: [MacDraftField<MusicAlbum>] = [.init(\.title), .init(\.artworkRevision)]
        var draft = MacDraft(album("a", title: "Old", year: 2020, revision: 1))
        draft.value.title = "New"
        draft.receive(album("a", title: "Old", year: 2020, revision: 2), fields: fields)
        XCTAssertEqual(draft.value.title, "New")
        XCTAssertEqual(draft.value.artworkRevision, 2)
        XCTAssertTrue(draft.isDirty)
        draft.discard()
        XCTAssertEqual(draft.value.title, "Old")
        XCTAssertEqual(draft.value.artworkRevision, 2, "Discard returns to the latest saved version, not the first one")
    }

    func testSavedDraftAdoptsTheLibrarysNormalisedValue() {
        var draft = MacDraft(album("a", title: "Old", year: 2020))
        draft.value.title = "  New  "
        draft.markSaving()
        XCTAssertFalse(draft.isDirty)
        draft.receive(album("a", title: "New", year: 2020), fields: [.init(\.title)])
        XCTAssertEqual(draft.value.title, "New")
        XCTAssertFalse(draft.isDirty)
        XCTAssertNotNil(draft.savedAt)
    }

    func testBackAndForwardBehaveLikeABrowser() {
        let router = MacRouter()
        router.open(.album("a"))
        router.open(.artist("b"))
        router.goBack()
        XCTAssertEqual(router.route, .album("a"))
        router.goForward()
        XCTAssertEqual(router.route, .artist("b"))
        router.goBack()
        router.open(.settings)
        XCTAssertTrue(router.forwardStack.isEmpty, "Opening a new page drops the forward history")
        router.open(.settings)
        XCTAssertEqual(router.backStack, [.home, .album("a")], "Reopening the current page adds no history")
    }

    func testUnsavedEditsAreNotDroppedWithoutAsking() {
        let router = MacRouter(editing: .album("a"))
        router.editorIsDirty = true
        router.edit(.track("t"))
        XCTAssertEqual(router.editing, .album("a"))
        XCTAssertEqual(router.pendingEditorChange, .switchTo(.track("t")))
        router.discardAndApplyPendingChange()
        XCTAssertEqual(router.editing, .track("t"))
        XCTAssertFalse(router.editorIsDirty)

        router.editorIsDirty = true
        router.closeEditor(force: true)
        XCTAssertNil(router.editing, "A deleted item closes its editor without asking")
    }

    func testTrackTableDropsColumnsAsThePanelNarrows() {
        let wide = MacTrackLayout(columns: .playlist, width: 1200)
        XCTAssertTrue(wide.showsDateAdded)
        XCTAssertNotNil(wide.albumWidth)
        let medium = MacTrackLayout(columns: .playlist, width: 800)
        XCTAssertFalse(medium.showsDateAdded)
        XCTAssertNotNil(medium.albumWidth)
        let narrow = MacTrackLayout(columns: .playlist, width: 600)
        XCTAssertNil(narrow.albumWidth)
        XCTAssertNil(MacTrackLayout(columns: .album, width: 1400).albumWidth, "Album pages never repeat the album")
    }

    func testIndexOrdersShelvesFromTheLibrary() {
        let catalog = MusicCatalog(
            revision: 1,
            generatedAt: .now,
            artists: [MusicArtist(id: "artist", name: "Artist", sortName: "Artist", albumIDs: ["old", "new"])],
            albums: [album("old", title: "Old", year: 2010, genre: "rap"), album("new", title: "New", year: 2024, genre: "Rap")],
            tracks: [track("old-1", album: "old", addedAt: 10), track("new-1", album: "new", addedAt: 20)]
        )
        let index = MacCatalogIndex(catalog)
        XCTAssertEqual(index.recentlyAdded.map(\.id), ["new", "old"])
        XCTAssertEqual(index.albumsByArtist["artist"]?.map(\.id), ["new", "old"])
        XCTAssertEqual(index.genres.map(\.name), ["Rap"], "Genres group regardless of letter case")
        XCTAssertEqual(index.artistsByName["artist"]?.id, "artist")
    }

    func testCollectionDurationsReadLikeSpotify() {
        XCTAssertEqual(MacFormat.collectionDuration(45 * 60 + 30), "45 min 30 sec")
        XCTAssertEqual(MacFormat.collectionDuration(3 * 3600 + 59 * 60), "3 hr 59 min")
        XCTAssertEqual(MacFormat.songs(1), "1 song")
    }
}
