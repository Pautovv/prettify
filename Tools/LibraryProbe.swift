import Foundation

@main
enum LibraryProbe {
    static func main() throws {
        let root = CommandLine.arguments.dropFirst().first ?? "/Users/pautov/musicc"
        let started = Date()
        let library = try LibraryIndexer.scan(root: URL(fileURLWithPath: root, isDirectory: true))
        let catalog = library.catalog
        let duplicateIDs = Dictionary(grouping: catalog.tracks, by: \.id).filter { $0.value.count > 1 }
        let syncedLyrics = catalog.tracks.filter(\.hasSyncedLyrics).count
        let artwork = catalog.tracks.filter(\.hasArtwork).count

        print("artists=\(catalog.artists.count)")
        print("albums=\(catalog.albums.count)")
        print("tracks=\(catalog.tracks.count)")
        let formats = Dictionary(grouping: catalog.tracks, by: \.fileExtension)
            .map { "\($0.key):\($0.value.count)" }.sorted().joined(separator: ",")
        print("formats=\(formats)")
        print("artwork=\(artwork)")
        print("synced_lyrics=\(syncedLyrics)")
        print("issues=\(library.issues.count)")
        print("duplicate_track_ids=\(duplicateIDs.count)")
        let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
        print("scan_seconds=\(elapsed)")

        if !duplicateIDs.isEmpty {
            for (id, tracks) in duplicateIDs.prefix(10) {
                print("duplicate \(id): \(tracks.map(\.title).joined(separator: ", "))")
            }
        }
        if !library.issues.isEmpty {
            for issue in library.issues.prefix(10) {
                print("issue \(issue.path): \(issue.message)")
            }
        }
    }
}
