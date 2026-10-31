import SwiftUI

// MARK: - Home

private enum MacHomeFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case albums = "Albums"
    case artists = "Artists"
    case playlists = "Playlists"

    var id: String { rawValue }
}

private struct MacQuickItem: Identifiable {
    enum Kind {
        case liked
        case playlist(MusicPlaylist)
        case album(MusicAlbum)
    }

    let kind: Kind

    var id: String {
        switch kind {
        case .liked: return "liked"
        case .playlist(let playlist): return "playlist-\(playlist.id)"
        case .album(let album): return "album-\(album.id)"
        }
    }
}

struct MacHomePage: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    @State private var filter: MacHomeFilter = .all
    @State private var tint = MacPalette.defaultHero
    @State private var restingTint = MacPalette.defaultHero
    @State private var width: CGFloat = 900

    private var state: UserLibraryState { model.server.userState }
    private var singles: [MusicAlbum] {
        model.index.recentlyAdded.filter { $0.releaseType == .single || $0.releaseType == .ep }
    }
    private var topArtists: [MusicArtist] {
        model.library.catalog.artists.sorted {
            let left = model.index.albumsByArtist[$0.id]?.count ?? 0
            let right = model.index.albumsByArtist[$1.id]?.count ?? 0
            return left == right ? $0.sortName < $1.sortName : left > right
        }
    }

    private var quickItems: [MacQuickItem] {
        var items = [MacQuickItem(kind: .liked)]
        items += state.playlists.sorted { $0.isPinned && !$1.isPinned }.prefix(3).map { MacQuickItem(kind: .playlist($0)) }
        items += model.index.recentlyAdded.prefix(8 - items.count).map { MacQuickItem(kind: .album($0)) }
        return items
    }

    var body: some View {
        MacPageScaffold(title: "Home", tint: tint, dockAfter: 40) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    ForEach(MacHomeFilter.allCases) { option in
                        Button(option.rawValue) {
                            withAnimation(.easeOut(duration: 0.15)) { filter = option }
                        }
                        .buttonStyle(MacChipStyle(isSelected: filter == option))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 24)

                if model.library.catalog.albums.isEmpty {
                    emptyLibrary
                } else {
                    switch filter {
                    case .all: everything
                    case .albums:
                        MacCardGrid { ForEach(model.index.recentlyAdded) { MacAlbumCard(album: $0) } }
                    case .artists:
                        MacCardGrid { ForEach(topArtists) { MacArtistCard(artist: $0) } }
                    case .playlists:
                        MacCardGrid {
                            ForEach(state.playlists) { MacPlaylistCard(playlist: $0, owner: state.profile.nickname) }
                        }
                    }
                }
            }
            .background(alignment: .top) {
                LinearGradient(colors: [tint.opacity(0.75), tint.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 340)
                    .animation(.easeInOut(duration: 0.6), value: tint)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: model.index.recentlyAdded.first.map { "\($0.id)-\($0.artworkRevision ?? 0)" }) {
            guard let album = model.index.recentlyAdded.first else { return }
            restingTint = await MacArtworkLoader.heroColor(for: album, library: model.library)
            tint = restingTint
        }
    }

    private var everything: some View {
        VStack(alignment: .leading, spacing: 36) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: width > 980 ? 4 : 2),
                spacing: 8
            ) {
                ForEach(quickItems) { item in
                    MacQuickTile(item: item) { color in
                        tint = color ?? restingTint
                    }
                }
            }
            .padding(.horizontal, 24)

            VStack(alignment: .leading, spacing: 28) {
                MacShelf(title: "Recently added", items: Array(model.index.recentlyAdded.prefix(24)),
                         showAll: { router.open(.grid(.recentlyAdded)) }) { MacAlbumCard(album: $0) }
                MacShelf(title: "Your playlists", items: state.playlists,
                         showAll: { router.open(.grid(.playlists)) }) {
                    MacPlaylistCard(playlist: $0, owner: state.profile.nickname)
                }
                MacShelf(title: "Your artists", items: Array(topArtists.prefix(24)),
                         showAll: { router.open(.grid(.artists)) }) { MacArtistCard(artist: $0) }
                MacShelf(title: "Singles and EPs", items: Array(singles.prefix(24)),
                         showAll: { router.open(.grid(.singles)) }) { MacAlbumCard(album: $0) }
                ForEach(model.index.genres.prefix(3), id: \.name) { genre in
                    MacShelf(title: genre.name, items: genre.albums,
                             showAll: { router.open(.grid(.genre(genre.name))) }) { MacAlbumCard(album: $0) }
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private var emptyLibrary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.isScanning ? "Reading your music folder…" : "Your library is empty")
                .prettifyTitle(32)
            Text(model.isScanning ? "Covers and songs appear here in a moment." : "Choose the folder with your music in Settings.")
                .foregroundStyle(MacPalette.subtle)
            if !model.isScanning {
                Button("Open Settings") { router.open(.settings) }
                    .buttonStyle(MacPillButtonStyle(prominent: true, height: 40))
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 40)
    }
}

/// The compact tiles at the top of Spotify's home; hovering one tints the page with its cover.
private struct MacQuickTile: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let item: MacQuickItem
    let onHoverColor: (Color?) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            artwork
                .frame(width: 64, height: 64)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4))
                .shadow(color: .black.opacity(0.3), radius: 6, x: 2)
            Text(title)
                .font(PrettifyFont.text(14, weight: .bold))
                .lineLimit(2)
                .padding(.horizontal, 12)
            Spacer(minLength: 0)
            if let edit = editTarget {
                Button { router.edit(edit) } label: { Image(systemName: "pencil") }
                    .buttonStyle(MacGreenCircleButtonStyle(size: 32))
                    .opacity(hovering ? 1 : 0)
                    .padding(.trailing, 10)
                    .help("Edit details")
            }
        }
        .frame(height: 64)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(hovering ? 0.2 : 0.1)))
        .contentShape(Rectangle())
        .onTapGesture { router.open(route) }
        .onHover { inside in
            hovering = inside
            guard inside else { onHoverColor(nil); return }
            Task { onHoverColor(await color()) }
        }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private var title: String {
        switch item.kind {
        case .liked: return "Liked Songs"
        case .playlist(let playlist): return playlist.name
        case .album(let album): return album.title
        }
    }

    private var route: MacRoute {
        switch item.kind {
        case .liked: return .liked
        case .playlist(let playlist): return .playlist(playlist.id)
        case .album(let album): return .album(album.id)
        }
    }

    private var editTarget: MacEditTarget? {
        switch item.kind {
        case .liked: return nil
        case .playlist(let playlist): return .playlist(playlist.id)
        case .album(let album): return .album(album.id)
        }
    }

    @ViewBuilder
    private var artwork: some View {
        switch item.kind {
        case .liked: MacLikedSongsArtwork(cornerRadius: 0)
        case .playlist(let playlist): MacPlaylistArtwork(playlist: playlist, cornerRadius: 0, maxPixelSize: 200)
        case .album(let album): MacAlbumArtwork(album: album, cornerRadius: 0, maxPixelSize: 200)
        }
    }

    private func color() async -> Color {
        switch item.kind {
        case .liked:
            return Color(red: 0.31, green: 0.2, blue: 0.75)
        case .playlist(let playlist):
            let firstAlbum = playlist.trackIDs.lazy.compactMap { model.index.tracks[$0] }.first.flatMap { model.index.albums[$0.albumID] }
            guard let album = firstAlbum else { return MacPalette.defaultHero }
            return await MacArtworkLoader.heroColor(for: album, library: model.library)
        case .album(let album):
            return await MacArtworkLoader.heroColor(for: album, library: model.library)
        }
    }
}

// MARK: - Grid pages

struct MacGridPage: View {
    @EnvironmentObject private var model: MacLibraryModel
    let kind: MacGridKind
    @ObservedObject var server: LibraryServer

    var body: some View {
        MacPageScaffold(title: kind.title, dockAfter: 30) {
            VStack(alignment: .leading, spacing: 16) {
                Text(kind.title)
                    .prettifyTitle(32)
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
                MacCardGrid {
                    switch kind {
                    case .recentlyAdded:
                        ForEach(model.index.recentlyAdded) { MacAlbumCard(album: $0) }
                    case .singles:
                        ForEach(model.index.recentlyAdded.filter { $0.releaseType == .single || $0.releaseType == .ep }) {
                            MacAlbumCard(album: $0, subtitle: "\($0.releaseTypeName) • \($0.artistName)")
                        }
                    case .artists:
                        ForEach(model.library.catalog.artists.sorted { $0.sortName.localizedStandardCompare($1.sortName) == .orderedAscending }) {
                            MacArtistCard(artist: $0)
                        }
                    case .playlists:
                        ForEach(server.userState.playlists) { MacPlaylistCard(playlist: $0, owner: server.userState.profile.nickname) }
                    case .genre(let name):
                        ForEach(model.index.genres.first { $0.name == name }?.albums ?? []) { MacAlbumCard(album: $0) }
                    }
                }
            }
        }
    }
}

// MARK: - Search

private enum MacSearchFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case songs = "Songs"
    case albums = "Albums"
    case artists = "Artists"
    case playlists = "Playlists"

    var id: String { rawValue }
}

private enum MacTopResult {
    case artist(MusicArtist)
    case album(MusicAlbum)
    case playlist(MusicPlaylist)
    case track(MusicTrack)
}

struct MacSearchPage: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    @State private var filter: MacSearchFilter = .all
    @State private var width: CGFloat = 900

    private var query: String { router.searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ text: String) -> Bool { text.localizedStandardContains(query) }

    private var tracks: [MusicTrack] {
        Array(model.library.catalog.tracks.filter {
            matches($0.title) || $0.artistNames.contains(where: matches) || matches($0.albumTitle)
        }.prefix(60))
    }
    private var albums: [MusicAlbum] {
        model.library.catalog.albums.filter { matches($0.title) || matches($0.artistName) }
    }
    private var artists: [MusicArtist] {
        model.library.catalog.artists.filter { matches($0.name) }
    }
    private var playlists: [MusicPlaylist] {
        model.server.userState.playlists.filter { matches($0.name) }
    }

    var body: some View {
        MacPageScaffold(title: query.isEmpty ? "Browse all" : "Search", dockAfter: 30) {
            if query.isEmpty {
                browse
            } else {
                results
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // Spotify's colourful category tiles, built from the library's own genres.
    private static let tileColors: [Color] = [
        Color(red: 0.88, green: 0.2, blue: 0), Color(red: 0.12, green: 0.2, blue: 0.39),
        Color(red: 0.91, green: 0.07, blue: 0.36), Color(red: 0.08, green: 0.54, blue: 0.03),
        Color(red: 0.74, green: 0.35, blue: 0.03), Color(red: 0.55, green: 0.4, blue: 0.67),
        Color(red: 0.91, green: 0.08, blue: 0.16), Color(red: 0.31, green: 0.22, blue: 0.31),
        Color(red: 0.28, green: 0.49, blue: 0.58), Color(red: 0.05, green: 0.45, blue: 0.93),
        Color(red: 0.86, green: 0.08, blue: 0.55), Color(red: 0.15, green: 0.52, blue: 0.42)
    ]

    private var browse: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Browse all")
                .prettifyTitle(24)
                .padding(.top, 28)
            let fixed: [(String, MacGridKind, MusicAlbum?)] = [
                ("Recently added", .recentlyAdded, model.index.recentlyAdded.first),
                ("Singles and EPs", .singles, model.index.recentlyAdded.first { $0.releaseType == .single || $0.releaseType == .ep }),
                ("Artists", .artists, model.index.recentlyAdded.dropFirst().first),
                ("Playlists", .playlists, nil)
            ]
            let genres = model.index.genres.map { ($0.name, MacGridKind.genre($0.name), $0.albums.first) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16)], spacing: 16) {
                ForEach(Array((fixed + genres).enumerated()), id: \.offset) { index, tile in
                    MacBrowseTile(title: tile.0, color: Self.tileColors[index % Self.tileColors.count], album: tile.2) {
                        router.open(.grid(tile.1))
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }

    private var results: some View {
        let tracks = tracks, albums = albums, artists = artists, playlists = playlists
        return VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 8) {
                ForEach(MacSearchFilter.allCases) { option in
                    Button(option.rawValue) { filter = option }
                        .buttonStyle(MacChipStyle(isSelected: filter == option))
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)

            if tracks.isEmpty, albums.isEmpty, artists.isEmpty, playlists.isEmpty {
                VStack(spacing: 10) {
                    Text("No results found for \"\(query)\"")
                        .prettifyTitle(24)
                    Text("Check the spelling, or search for an artist, album or song title.")
                        .foregroundStyle(MacPalette.subtle)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 80)
            } else {
                switch filter {
                case .all:
                    allResults(tracks: tracks, albums: albums, artists: artists, playlists: playlists)
                case .songs:
                    MacTrackTable(tracks: tracks, columns: .list) { MacTrackMenuItems(track: $0) }
                case .albums:
                    MacCardGrid { ForEach(albums) { MacAlbumCard(album: $0, subtitle: "\($0.year.map(String.init) ?? "") • \($0.artistName)") } }
                case .artists:
                    MacCardGrid { ForEach(artists) { MacArtistCard(artist: $0) } }
                case .playlists:
                    MacCardGrid {
                        ForEach(playlists) { MacPlaylistCard(playlist: $0, owner: model.server.userState.profile.nickname) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func allResults(tracks: [MusicTrack], albums: [MusicAlbum], artists: [MusicArtist], playlists: [MusicPlaylist]) -> some View {
        let top = topResult(tracks: tracks, albums: albums, artists: artists, playlists: playlists)
        let layout = width > 820 ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
        layout {
            if let top {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Top result").prettifyTitle(24)
                    MacTopResultCard(result: top)
                }
                .frame(maxWidth: width > 820 ? 440 : .infinity, alignment: .leading)
            }
            if !tracks.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Songs").prettifyTitle(24)
                    VStack(spacing: 0) {
                        ForEach(tracks.prefix(4)) { MacCompactTrackRow(track: $0) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 24)

        VStack(alignment: .leading, spacing: 28) {
            MacShelf(title: "Artists", items: artists, showAll: artists.count > 1 ? { filter = .artists } : nil) { MacArtistCard(artist: $0) }
            MacShelf(title: "Albums", items: albums, showAll: albums.count > 1 ? { filter = .albums } : nil) {
                MacAlbumCard(album: $0, subtitle: "\($0.year.map(String.init) ?? "") • \($0.artistName)")
            }
            MacShelf(title: "Playlists", items: playlists) {
                MacPlaylistCard(playlist: $0, owner: model.server.userState.profile.nickname)
            }
        }
        .padding(.horizontal, 12)
    }

    private func topResult(tracks: [MusicTrack], albums: [MusicAlbum], artists: [MusicArtist], playlists: [MusicPlaylist]) -> MacTopResult? {
        func score(_ text: String) -> Int {
            if text.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame { return 3 }
            if text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil { return 2 }
            return text.localizedStandardContains(query) ? 1 : 0
        }
        var candidates: [(Int, MacTopResult)] = []
        if let artist = artists.max(by: { score($0.name) < score($1.name) }) { candidates.append((score(artist.name) * 10 + 3, .artist(artist))) }
        if let album = albums.max(by: { score($0.title) < score($1.title) }) { candidates.append((score(album.title) * 10 + 2, .album(album))) }
        if let playlist = playlists.max(by: { score($0.name) < score($1.name) }) { candidates.append((score(playlist.name) * 10 + 1, .playlist(playlist))) }
        if let track = tracks.max(by: { score($0.title) < score($1.title) }) { candidates.append((score(track.title) * 10, .track(track))) }
        return candidates.max { $0.0 < $1.0 }?.1
    }
}

private struct MacBrowseTile: View {
    let title: String
    let color: Color
    let album: MusicAlbum?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            color
            Text(title)
                .prettifyTitle(22)
                .lineLimit(2)
                .padding(16)
            if let album {
                MacAlbumArtwork(album: album, cornerRadius: 4, maxPixelSize: 240)
                    .frame(width: 96, height: 96)
                    .rotationEffect(.degrees(25))
                    .shadow(color: .black.opacity(0.35), radius: 8, x: -2, y: 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .offset(x: 18, y: 6)
            }
        }
        .aspectRatio(1.25, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .brightness(hovering ? 0.04 : 0)
        .scaleEffect(hovering ? 1.015 : 1)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onTapGesture(perform: action)
    }
}

private struct MacTopResultCard: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let result: MacTopResult
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            artwork
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 6)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .prettifyTitle(30)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(kind)
                    if let creator {
                        Text("•")
                        Text(creator).foregroundStyle(.white)
                    }
                }
                .font(PrettifyFont.text(14, weight: .medium))
                .foregroundStyle(MacPalette.subtle)
                .lineLimit(1)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hovering ? 0.12 : 0.07)))
        .overlay(alignment: .bottomTrailing) {
            Button(action: edit) { Image(systemName: "pencil") }
                .buttonStyle(MacGreenCircleButtonStyle(size: 48))
                .opacity(hovering ? 1 : 0)
                .offset(y: hovering ? 0 : 8)
                .padding(20)
                .help("Edit details")
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onTapGesture(perform: open)
    }

    @ViewBuilder
    private var artwork: some View {
        switch result {
        case .artist(let artist): MacArtistArtwork(artist: artist, maxPixelSize: 300)
        case .album(let album): MacAlbumArtwork(album: album, cornerRadius: 6, maxPixelSize: 300)
        case .playlist(let playlist): MacPlaylistArtwork(playlist: playlist, cornerRadius: 6, maxPixelSize: 300)
        case .track(let track):
            if let album = model.index.albums[track.albumID] {
                MacAlbumArtwork(album: album, cornerRadius: 6, maxPixelSize: 300)
            } else {
                MacArtworkPlaceholder()
            }
        }
    }

    private var title: String {
        switch result {
        case .artist(let artist): return artist.name
        case .album(let album): return album.title
        case .playlist(let playlist): return playlist.name
        case .track(let track): return track.title
        }
    }

    private var kind: String {
        switch result {
        case .artist: return "Artist"
        case .album(let album): return album.releaseTypeName
        case .playlist: return "Playlist"
        case .track: return "Song"
        }
    }

    private var creator: String? {
        switch result {
        case .artist: return nil
        case .album(let album): return album.artistName
        case .playlist: return model.server.userState.profile.nickname
        case .track(let track): return track.artistNames.joined(separator: ", ")
        }
    }

    private func open() {
        switch result {
        case .artist(let artist): router.open(.artist(artist.id))
        case .album(let album): router.open(.album(album.id))
        case .playlist(let playlist): router.open(.playlist(playlist.id))
        case .track(let track): router.open(.album(track.albumID))
        }
    }

    private func edit() {
        switch result {
        case .artist(let artist): router.edit(.artist(artist.id))
        case .album(let album): router.edit(.album(album.id))
        case .playlist(let playlist): router.edit(.playlist(playlist.id))
        case .track(let track): router.edit(.track(track.id))
        }
    }
}

/// A search-result song: cover, title, artists and duration.
struct MacCompactTrackRow: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let track: MusicTrack
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let album = model.index.albums[track.albumID] {
                    MacAlbumArtwork(album: album, cornerRadius: 4, maxPixelSize: 120)
                } else {
                    MacArtworkPlaceholder()
                }
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(PrettifyFont.text(16, weight: .medium))
                    .foregroundStyle(router.editing == .track(track.id) ? PrettifyTheme.accent : .white)
                    .lineLimit(1)
                MacArtistLinks(names: track.artistNames, highlighted: hovering)
            }
            Spacer(minLength: 12)
            Text(track.duration.prettifyClock)
                .font(PrettifyFont.text(14, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(MacPalette.subtle)
            MacMoreMenu(size: 20) { MacTrackMenuItems(track: track) }
                .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(hovering ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { router.edit(.track(track.id)) }
        .contextMenu { MacTrackMenuItems(track: track) }
    }
}
