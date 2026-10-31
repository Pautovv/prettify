import XCTest
import SwiftUI
import AppKit
@testable import prettify

/// Renders the Mac window offscreen from the real library, read-only, for visual review.
/// Runs only when `PRETTIFY_SNAPSHOT_DIR` is set (pass `TEST_RUNNER_PRETTIFY_SNAPSHOT_DIR` to xcodebuild).
@MainActor
final class MacSnapshotTests: XCTestCase {
    func testRenderMainScreens() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["PRETTIFY_SNAPSHOT_DIR"] else {
            throw XCTSkip("Set PRETTIFY_SNAPSHOT_DIR to render the Mac screens.")
        }
        let root = URL(fileURLWithPath: environment["PRETTIFY_SNAPSHOT_LIBRARY"] ?? "/Users/pautov/musicc", isDirectory: true)
        let scanned = try await Task.detached { try LibraryIndexer.scan(root: root) }.value
        let model = MacLibraryModel(preview: scanned, rootURL: root, edits: MacLibraryModel.savedEditsForPreview())
        let catalog = model.library.catalog
        try XCTSkipIf(catalog.albums.isEmpty, "The library at \(root.path) is empty.")

        let album = model.index.recentlyAdded.max { $0.trackIDs.count < $1.trackIDs.count } ?? catalog.albums[0]
        let artist = catalog.artists.first { model.artistArtwork(artistID: $0.id) != nil }
            ?? catalog.artists.max { (model.index.albumsByArtist[$0.id]?.count ?? 0) < (model.index.albumsByArtist[$1.id]?.count ?? 0) }
            ?? catalog.artists[0]
        let plainArtist = catalog.artists.first { model.artistArtwork(artistID: $0.id) == nil && (model.index.albumsByArtist[$0.id]?.count ?? 0) > 1 }
        let playlist = model.server.userState.playlists.max { $0.trackIDs.count < $1.trackIDs.count }
        let track = model.index.tracks(for: album).first { $0.hasSyncedLyrics } ?? model.index.tracks(for: album)[0]

        var screens: [(String, MacRoute, MacEditTarget?, String)] = [
            ("01-home", .home, nil, ""),
            ("02-album", .album(album.id), nil, ""),
            ("03-album-edit", .album(album.id), .album(album.id), ""),
            ("04-track-edit", .album(album.id), .track(track.id), ""),
            ("05-artist", .artist(artist.id), nil, ""),
            ("07-artist-edit", .artist(artist.id), .artist(artist.id), ""),
            ("08-search-browse", .search, nil, ""),
            ("09-search-results", .search, nil, String(artist.name.prefix(4))),
            ("10-liked", .liked, nil, ""),
            ("11-settings", .settings, nil, "")
        ]
        if let plainArtist { screens.append(("06-artist-no-photo", .artist(plainArtist.id), nil, "")) }
        if let playlist {
            screens.append(("12-playlist", .playlist(playlist.id), nil, ""))
            screens.append(("13-playlist-edit", .playlist(playlist.id), .playlist(playlist.id), ""))
        }

        let size = CGSize(
            width: Double(environment["PRETTIFY_SNAPSHOT_WIDTH"] ?? "") ?? 1440,
            height: Double(environment["PRETTIFY_SNAPSHOT_HEIGHT"] ?? "") ?? 900
        )
        for (name, route, editing, query) in screens {
            let router = MacRouter(route: route, editing: editing)
            router.searchText = query
            let host = NSHostingView(rootView: MacRootView()
                .environmentObject(model)
                .environmentObject(router)
                .preferredColorScheme(.dark)
                .frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            window.orderFrontRegardless()
            // Covers decode in the background; give them time to land.
            for _ in 0..<6 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(500))
            }
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
            window.orderOut(nil)
        }
    }
}
