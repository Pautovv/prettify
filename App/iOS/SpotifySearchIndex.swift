import Foundation

struct SpotifySearchSnapshot: Sendable {
    var artists: [MusicArtist]
    var albums: [MusicAlbum]
    var tracks: [MusicTrack]

    static let empty = SpotifySearchSnapshot(artists: [], albums: [], tracks: [])
}

struct SpotifySearchIndex: Sendable {
    private struct ArtistEntry: Sendable {
        let value: MusicArtist
        let searchable: String
    }

    private struct AlbumEntry: Sendable {
        let value: MusicAlbum
        let searchable: String
    }

    private struct TrackEntry: Sendable {
        let value: MusicTrack
        let searchable: String
    }

    private let artists: [ArtistEntry]
    private let albums: [AlbumEntry]
    private let tracks: [TrackEntry]

    static let empty = SpotifySearchIndex(artists: [], albums: [], tracks: [])

    init(catalog: MusicCatalog) {
        artists = catalog.artists
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { ArtistEntry(value: $0, searchable: $0.name.prettifyNormalized) }

        albums = catalog.albums
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map {
                AlbumEntry(
                    value: $0,
                    searchable: [$0.title, $0.artistName, $0.genre ?? ""]
                        .joined(separator: " ")
                        .prettifyNormalized
                )
            }

        tracks = catalog.tracks
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map {
                TrackEntry(
                    value: $0,
                    searchable: [$0.title, $0.artistNames.joined(separator: " "), $0.albumTitle, $0.genre ?? ""]
                        .joined(separator: " ")
                        .prettifyNormalized
                )
            }
    }

    private init(artists: [ArtistEntry], albums: [AlbumEntry], tracks: [TrackEntry]) {
        self.artists = artists
        self.albums = albums
        self.tracks = tracks
    }

    func results(for query: String) -> SpotifySearchSnapshot {
        let needle = query.prettifyNormalized
        guard !needle.isEmpty else {
            return SpotifySearchSnapshot(
                artists: artists.map(\.value),
                albums: albums.map(\.value),
                tracks: tracks.map(\.value)
            )
        }
        return SpotifySearchSnapshot(
            artists: artists.lazy.filter { $0.searchable.contains(needle) }.map(\.value),
            albums: albums.lazy.filter { $0.searchable.contains(needle) }.map(\.value),
            tracks: tracks.lazy.filter { $0.searchable.contains(needle) }.map(\.value)
        )
    }
}
