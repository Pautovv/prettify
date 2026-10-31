import XCTest

/// Drives the installed app the way a person would. The simulator needs a library
/// and a saved queue (so the mini player is showing); tests skip without one.
final class PrettifyUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // Listening history lives in UserDefaults; the runner passes it through.
        let environment = ProcessInfo.processInfo.environment
        if let recents = environment["PRETTIFY_RECENTS"] {
            app.launchArguments += ["-prettify.recentlyPlayedTrackIDs", recents]
        }
        if let contexts = environment["PRETTIFY_CONTEXTS"] {
            app.launchArguments += ["-prettify.recentContexts", contexts]
        }
    }

    // MARK: - The two playback bugs

    func testTappingASongShowsTheMiniPlayerAndKeepsTheFullPlayerClosed() throws {
        launch("-showLibrary")
        let liked = app.buttons["library.liked"]
        try requireLibrary(liked)
        liked.tap()

        let row = app.buttons.matching(identifier: "trackRow").element(boundBy: 1)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()

        XCTAssertTrue(miniPlayer.waitForExistence(timeout: 8), "the mini player has to appear once a song plays")
        sleep(1)
        XCTAssertFalse(element("nowPlaying").exists, "tapping a row must not open the full player")
        attach("tapped-song")

        miniPlayer.tap()
        XCTAssertTrue(element("nowPlaying").waitForExistence(timeout: 5), "the mini player opens the full player")
        attach("player-from-mini")
    }

    // MARK: - Nothing hides behind the mini player

    func testLastSongOfAPlaylistClearsTheMiniPlayer() throws {
        launch("-previewPlaylist")
        try requirePlayerBar()
        assertBottomReachable(matching: "trackRow", screen: "playlist")
    }

    func testLastLikedSongClearsTheMiniPlayer() throws {
        launch("-previewLiked")
        try requirePlayerBar()
        assertBottomReachable(matching: "trackRow", screen: "liked")
    }

    func testLastAlbumSongClearsTheMiniPlayer() throws {
        launch("-previewAlbum")
        try requirePlayerBar()
        assertBottomReachable(matching: "trackRow", screen: "album")
    }

    func testBottomOfYourLibraryClearsTheMiniPlayer() throws {
        launch("-showLibrary")
        try requirePlayerBar()
        assertBottomReachable(prefix: "library.", screen: "library")
    }

    func testBottomOfSearchClearsTheMiniPlayer() throws {
        launch("-showSearch")
        try requirePlayerBar()
        assertBottomReachable(prefix: "browse.", screen: "search")
    }

    func testBottomOfHomeClearsTheMiniPlayer() throws {
        launch()
        try requirePlayerBar()
        // Every card on Home links somewhere in the library.
        assertBottomReachable(prefix: "library.", screen: "home")
    }

    // MARK: - Screens, for a visual pass

    func testCaptureMainScreens() throws {
        launch()
        try requirePlayerBar()
        attach("home")

        app.buttons["tab.search"].tap()
        attach("search")

        app.buttons["tab.library"].tap()
        attach("library")

        app.buttons["tab.create"].tap()
        sleep(1)
        attach("create")
        app.swipeDown(velocity: .fast)
        sleep(1)

        app.buttons["Account"].firstMatch.tap()
        XCTAssertTrue(element("sidebar").waitForExistence(timeout: 3))
        sleep(1)
        attach("sidebar")

        app.buttons["Settings and privacy"].tap()
        sleep(1)
        attach("settings")

        app.buttons["tab.library"].tap()
        attach("library-reselected")
    }

    func testCaptureProfile() throws {
        launch("-previewProfile")
        sleep(2)
        attach("profile")
    }

    func testCapturePlayerAndQueue() throws {
        launch()
        try requirePlayerBar()
        miniPlayer.tap()
        XCTAssertTrue(element("nowPlaying").waitForExistence(timeout: 5))
        sleep(2)
        attach("player")
        app.swipeUp()
        sleep(1)
        attach("player-lyrics")
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        attach("player-about")
    }

    func testCaptureCollections() throws {
        launch("-showLibrary")
        try requirePlayerBar()
        app.buttons["library.liked"].tap()
        sleep(2)
        attach("liked")
        app.swipeUp()
        sleep(1)
        attach("liked-scrolled")
        app.buttons.matching(identifier: "trackMenu").element(boundBy: 2).tap()
        sleep(1)
        attach("track-menu")
    }

    func testCaptureAlbumAndArtist() throws {
        launch("-previewAlbum")
        try requirePlayerBar()
        sleep(2)
        attach("album")
        app.swipeUp(velocity: .slow)
        sleep(1)
        attach("album-scrolled")

        app.terminate()
        app.launchArguments = app.launchArguments.filter { $0 != "-previewAlbum" } + ["-previewArtist"]
        app.launch()
        sleep(3)
        attach("artist")
        app.swipeUp(velocity: .slow)
        sleep(1)
        attach("artist-scrolled")
    }

    func testCaptureSearchFlow() throws {
        launch("-showSearch")
        try requirePlayerBar()
        app.textFields.firstMatch.tap()
        sleep(1)
        attach("search-focused")
        app.textFields.firstMatch.typeText("sav")
        sleep(2)
        attach("search-results")
    }

    func testCaptureFullLyricsAndPlaylist() throws {
        launch("-previewPlaylist")
        try requirePlayerBar()
        sleep(2)
        attach("playlist")
        app.terminate()
        app.launchArguments = app.launchArguments.filter { $0 != "-previewPlaylist" } + ["-previewPlayerLyrics"]
        app.launch()
        sleep(3)
        let button = app.buttons["fullLyricsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        attach("lyrics-before-tap")
        XCTAssertLessThan(button.frame.maxY, app.frame.maxY, "the button should be on screen")
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(2)
        attach("lyrics-full")
        XCTAssertFalse(app.staticTexts["Verified Artist"].exists, "Show full lyrics must not open the artist page")
    }

    func testCaptureQueue() throws {
        launch()
        try requirePlayerBar()
        miniPlayer.tap()
        XCTAssertTrue(element("nowPlaying").waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["queueButton"].tap()
        sleep(2)
        attach("queue")
    }

    // MARK: - Helpers

    private var miniPlayer: XCUIElement { element("miniPlayer") }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func launch(_ arguments: String...) {
        app.launchArguments += arguments
        app.launch()
    }

    private func requireLibrary(_ element: XCUIElement) throws {
        guard element.waitForExistence(timeout: 8) else {
            throw XCTSkip("No library on this simulator; seed one before running UI tests.")
        }
    }

    private func requirePlayerBar() throws {
        guard miniPlayer.waitForExistence(timeout: 8) else {
            throw XCTSkip("No saved queue on this simulator, so there is no mini player to check against.")
        }
    }

    private func assertBottomReachable(matching identifier: String, screen: String) {
        assertBottomReachable(screen: screen) {
            app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex
        }
    }

    private func assertBottomReachable(prefix: String, screen: String) {
        assertBottomReachable(screen: screen) {
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
                .allElementsBoundByIndex
        }
    }

    /// Scrolls until the content stops moving, then checks the lowest item is fully
    /// above the mini player — the bug was that it stayed underneath and untappable.
    private func assertBottomReachable(screen: String, elements: () -> [XCUIElement]) {
        XCTAssertTrue(miniPlayer.waitForExistence(timeout: 5))
        var lastSignature = ""
        for _ in 0..<40 {
            app.swipeUp(velocity: .fast)
            let lowest = elements().filter(\.exists).max { $0.frame.maxY < $1.frame.maxY }
            let signature = lowest.map { "\($0.label)|\(Int($0.frame.maxY))" } ?? ""
            if signature == lastSignature { break }
            lastSignature = signature
        }
        sleep(1)
        attach("\(screen)-bottom")
        let lowest = elements().filter(\.exists).max { $0.frame.maxY < $1.frame.maxY }
        guard let lowest else { return XCTFail("\(screen): nothing to check") }
        XCTAssertLessThanOrEqual(
            lowest.frame.maxY, miniPlayer.frame.minY + 1,
            "\(screen): the last item (\(lowest.label)) ends at \(lowest.frame.maxY), under the mini player at \(miniPlayer.frame.minY)"
        )
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
