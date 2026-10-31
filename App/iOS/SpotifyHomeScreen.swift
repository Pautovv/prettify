import SwiftUI

enum SpotifyHomeFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case music = "Music"
    case playlists = "Playlists"
    var id: String { rawValue }
}

/// Something Home can link to: the same kinds Spotify mixes in its grid.
enum SpotifyHomeItem: Identifiable, Hashable, Sendable {
    case liked
    case playlist(MusicPlaylist)
    case album(MusicAlbum)
    case artist(MusicArtist)

    var id: String {
        switch self {
        case .liked: return "liked"
        case .playlist(let playlist): return "playlist-\(playlist.id)"
        case .album(let album): return "album-\(album.id)"
        case .artist(let artist): return "artist-\(artist.id)"
        }
    }

    var title: String {
        switch self {
        case .liked: return "Liked Songs"
        case .playlist(let playlist): return playlist.name
        case .album(let album): return album.title
        case .artist(let artist): return artist.name
        }
    }

    var isPlaylistLike: Bool {
        switch self {
        case .liked, .playlist: return true
        case .album, .artist: return false
        }
    }

    var libraryItem: SpotifyLibraryItem {
        switch self {
        case .liked: return .liked
        case .playlist(let playlist): return .playlist(playlist)
        case .album(let album): return .album(album)
        case .artist(let artist): return .artist(artist)
        }
    }
}

/// Everything Home shows, assembled once per library change so scrolling never
/// recomputes it.
struct SpotifyHomeShelves {
    var grid: [SpotifyHomeItem] = []
    var latestRelease: (artist: MusicArtist, album: MusicAlbum)?
    var rotation: [MusicTrack] = []
    var jumpBackIn: [SpotifyHomeItem] = []
    var topArtists: [MusicArtist] = []
    var playlists: [MusicPlaylist] = []
    var moreLike: (artist: MusicArtist, albums: [MusicAlbum])?
    var fromYourLibrary: [MusicAlbum] = []

    var isEmpty: Bool {
        grid.isEmpty && rotation.isEmpty && jumpBackIn.isEmpty && topArtists.isEmpty
            && playlists.isEmpty && fromYourLibrary.isEmpty
    }
}

struct SpotifyRecentHomeScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @State private var filter: SpotifyHomeFilter = .all
    @State private var shelves = SpotifyHomeShelves()
    @AppStorage(AppearanceKeys.homeRecent) private var showRotation = true
    @AppStorage(AppearanceKeys.homeArtists) private var showArtists = true
    @AppStorage(AppearanceKeys.homeJumpBackIn) private var showJumpBackIn = true
    @AppStorage(AppearanceKeys.homePlaylists) private var showPlaylists = true
    @AppStorage(AppearanceKeys.homeMoreLike) private var showMoreLike = true
    @AppStorage(AppearanceKeys.homeLibrary) private var showLibrary = true

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
    private let surface = Color(red: 0.07, green: 0.07, blue: 0.07)

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 30) {
                if !grid.isEmpty {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(grid) { item in
                            SpotifyHomeGridTile(item: item)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                if filter != .playlists, let latest = shelves.latestRelease {
                    SpotifyLatestReleaseCard(artist: latest.artist, album: latest.album)
                }

                if filter != .playlists, showRotation, !shelves.rotation.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle("Your recent rotation")
                        LazyVStack(spacing: 0) {
                            ForEach(shelves.rotation) { track in
                                SpotifyTrackRow(track: track, queue: shelves.rotation, showArtwork: true)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                if showJumpBackIn { itemShelf("Jump back in", items: jumpBackIn) }

                if filter != .playlists, showArtists {
                    itemShelf("Your top artists", items: shelves.topArtists.map(SpotifyHomeItem.artist))
                }

                if filter != .music, showPlaylists {
                    itemShelf("Your playlists", items: [SpotifyHomeItem.liked] + shelves.playlists.map(SpotifyHomeItem.playlist))
                }

                if filter != .playlists {
                    if showMoreLike, let more = shelves.moreLike, !more.albums.isEmpty {
                        itemShelf("More like \(more.artist.name)", items: more.albums.map(SpotifyHomeItem.album))
                    }
                    if showLibrary {
                        itemShelf("From your library", items: shelves.fromYourLibrary.map(SpotifyHomeItem.album))
                    }
                }

                if model.catalog.tracks.isEmpty {
                    SpotifyEmptyLibraryCard()
                        .padding(.horizontal, 16)
                } else if shelves.isEmpty {
                    emptyHint
                }
            }
            .padding(.top, 2)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .background {
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.16, green: 0.16, blue: 0.16), location: 0),
                    .init(color: surface, location: 0.32),
                    .init(color: surface, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .task(id: homeDataKey) { shelves = SpotifyHomeShelves(model: model) }
    }

    /// Changes whenever anything a shelf is built from changes.
    private var homeDataKey: String {
        [
            String(model.catalog.revision),
            String(model.userState.revision),
            model.recentlyPlayedTrackIDs.prefix(12).joined(separator: ","),
            model.recentContexts.prefix(12).map(\.id).joined(separator: ",")
        ].joined(separator: "|")
    }

    private var grid: [SpotifyHomeItem] {
        let items: [SpotifyHomeItem]
        switch filter {
        case .all: items = shelves.grid
        case .music: items = shelves.grid.filter { !$0.isPlaylistLike }
        case .playlists: items = shelves.grid.filter(\.isPlaylistLike)
        }
        // An odd tile would leave a hole in the two-column grid.
        return items.count.isMultiple(of: 2) ? items : Array(items.dropLast())
    }

    private var jumpBackIn: [SpotifyHomeItem] {
        switch filter {
        case .all: return shelves.jumpBackIn
        case .music: return shelves.jumpBackIn.filter { !$0.isPlaylistLike }
        case .playlists: return shelves.jumpBackIn.filter(\.isPlaylistLike)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { model.sidebarPresented = true } label: {
                SpotifyProfileAvatar(profile: model.userState.profile, size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Account")
            .padding(.trailing, 2)

            ForEach(SpotifyHomeFilter.allCases) { item in
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { filter = filter == item && item != .all ? .all : item }
                } label: {
                    Text(item.rawValue)
                        .font(PrettifyFont.text(14, weight: .semibold))
                        .padding(.horizontal, 15)
                        .frame(height: 34)
                        .background(filter == item ? PrettifyTheme.accent : Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(filter == item ? .black : .white)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(filter == item ? [.isSelected, .isButton] : .isButton)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .background {
            Color(red: 0.16, green: 0.16, blue: 0.16).opacity(0.96).ignoresSafeArea(edges: .top)
        }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Nothing here yet")
                .prettifyTitle(20)
            Text("Play something, like a song or pin a playlist and it will show up on Home.")
                .font(PrettifyFont.text(14, weight: .medium))
                .foregroundStyle(PrettifyTheme.subtle)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 30)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .prettifyTitle(23)
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func itemShelf(_ title: String, items: [SpotifyHomeItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 13) {
                sectionTitle(title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            SpotifyLibraryLink(item: item.libraryItem) {
                                SpotifyShelfCard(item: item)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollClipDisabled()
            }
        }
    }
}

/// Square (or round, for artists) card with a title and a one-line description.
struct SpotifyShelfCard: View {
    @EnvironmentObject private var model: PhoneAppModel
    let item: SpotifyHomeItem
    var width: CGFloat = 150

    private var isArtist: Bool {
        if case .artist = item { return true }
        return false
    }

    var body: some View {
        VStack(alignment: isArtist ? .center : .leading, spacing: 8) {
            SpotifyLibraryItemArtwork(item: item.libraryItem)
                .frame(width: width, height: width)
                .clipShape(isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 6, style: .continuous)))
            VStack(alignment: isArtist ? .center : .leading, spacing: 3) {
                Text(item.title)
                    .font(PrettifyFont.text(14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(PrettifyFont.text(13, weight: .medium))
                    .foregroundStyle(PrettifyTheme.subtle)
                    .lineLimit(2)
                    .multilineTextAlignment(isArtist ? .center : .leading)
            }
            .frame(width: width, alignment: isArtist ? .center : .leading)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shelfCard")
    }

    private var subtitle: String {
        switch item {
        case .liked: return "\(model.likedTracks.count) songs"
        case .playlist: return "Playlist • \(model.userState.profile.nickname)"
        case .album(let album): return "\(album.releaseTypeName) • \(album.artistName)"
        case .artist: return "Artist"
        }
    }
}

/// The small shrink Spotify applies while a card is held down.
struct SpotifyPressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.955 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

private struct SpotifyHomeGridTile: View {
    let item: SpotifyHomeItem

    private var isArtist: Bool {
        if case .artist = item { return true }
        return false
    }

    var body: some View {
        SpotifyLibraryLink(item: item.libraryItem) {
            HStack(spacing: 9) {
                SpotifyLibraryItemArtwork(item: item.libraryItem)
                    .frame(width: 56, height: 56)
                    .clipShape(isArtist ? AnyShape(Circle()) : AnyShape(Rectangle()))
                Text(item.title)
                    .font(PrettifyFont.text(13.5, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 6)
            }
            .frame(height: 56)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }
}

/// "Latest release from <artist>": the big card Spotify puts under the grid.
private struct SpotifyLatestReleaseCard: View {
    @EnvironmentObject private var model: PhoneAppModel
    let artist: MusicArtist
    let album: MusicAlbum

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink(value: artist) {
                HStack(spacing: 12) {
                    SpotifyArtistArtwork(artist: artist)
                        .frame(width: 46, height: 46)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Latest release from")
                            .font(PrettifyFont.text(13, weight: .medium))
                            .foregroundStyle(PrettifyTheme.subtle)
                        Text(artist.name)
                            .prettifyTitle(22)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)

            NavigationLink(value: album) {
                HStack(spacing: 0) {
                    AlbumArtworkView(album: album, cornerRadius: 0, maxPixelSize: 420)
                        .frame(width: 150, height: 150)
                        .clipped()
                        .contentShape(Rectangle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text([album.releaseTypeName, album.year.map(String.init)].compactMap { $0 }.joined(separator: " • "))
                            .font(PrettifyFont.text(13, weight: .medium))
                            .foregroundStyle(PrettifyTheme.subtle)
                        Text(album.title)
                            .font(PrettifyFont.text(16, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(album.artistName)
                            .font(PrettifyFont.text(14, weight: .medium))
                            .foregroundStyle(PrettifyTheme.subtle)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        HStack {
                            Button { model.toggleSavedAlbum(album) } label: {
                                SpotifyAddedIcon(isAdded: model.isAlbumSaved(album), size: 26, idleColor: .white.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(model.isAlbumSaved(album) ? "Remove from Your Library" : "Add to Your Library")
                            Spacer()
                            Button {
                                let tracks = model.tracks(in: album)
                                if let first = tracks.first { model.play(first, queue: tracks, source: .album(album)) }
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundStyle(.black)
                                    .frame(width: 42, height: 42)
                                    .background(.white, in: Circle())
                            }
                            .buttonStyle(SpotifyPressableCardStyle())
                            .accessibilityLabel("Play \(album.title)")
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 150)
                .background(Color.white.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(SpotifyPressableCardStyle())
        }
        .padding(.horizontal, 16)
    }
}

extension SpotifyHomeShelves {
    @MainActor
    init(model: PhoneAppModel) {
        self.init()
        let recentTracks = model.recentlyPlayedTracks
        let contexts = Self.resolve(model.recentContexts, model: model)
        let recentAlbums = Self.albums(for: recentTracks, model: model)

        // Spotify's grid is simply "what you played from lately".
        var picks: [SpotifyHomeItem] = []
        func add(_ item: SpotifyHomeItem) {
            guard picks.count < 8, !picks.contains(item) else { return }
            picks.append(item)
        }
        contexts.forEach(add)
        if !model.likedTracks.isEmpty { add(.liked) }
        model.pinnedPlaylists.map(SpotifyHomeItem.playlist).forEach(add)
        recentAlbums.map(SpotifyHomeItem.album).forEach(add)
        model.userState.playlists.sorted { $0.updatedAt > $1.updatedAt }.map(SpotifyHomeItem.playlist).forEach(add)
        grid = picks

        rotation = Array(recentTracks.prefix(4))
        topArtists = Self.topArtists(recentTracks: recentTracks, contexts: contexts, model: model)

        // Older contexts the grid had no room for, then albums from recent songs.
        var jump: [SpotifyHomeItem] = []
        for item in contexts + recentAlbums.map(SpotifyHomeItem.album)
        where !jump.contains(item) && !grid.contains(item) {
            jump.append(item)
            if jump.count == 12 { break }
        }
        jumpBackIn = jump

        playlists = model.userState.playlists.sorted { $0.updatedAt > $1.updatedAt }
        let savedIDs = model.userState.savedAlbumIDs ?? []
        fromYourLibrary = model.catalog.albums.filter { savedIDs.contains($0.id) }

        latestRelease = Self.latestRelease(from: topArtists, model: model)

        let shown = Set(recentAlbums.prefix(6).map(\.id))
        if let anchor = topArtists.first {
            let albums = model.releases(for: anchor).filter { !shown.contains($0.id) }
            if !albums.isEmpty { moreLike = (anchor, Array(albums.prefix(12))) }
        }
    }

    @MainActor
    private static func resolve(_ contexts: [RecentContext], model: PhoneAppModel) -> [SpotifyHomeItem] {
        contexts.compactMap { context in
            switch context.kind {
            case .liked:
                return model.likedTracks.isEmpty ? nil : .liked
            case .playlist:
                return model.userState.playlists.first { $0.id.uuidString == context.id }.map(SpotifyHomeItem.playlist)
            case .album:
                return model.album(id: context.id).map(SpotifyHomeItem.album)
            case .artist:
                return model.artist(id: context.id).map(SpotifyHomeItem.artist)
            }
        }
    }

    @MainActor
    private static func albums(for tracks: [MusicTrack], model: PhoneAppModel) -> [MusicAlbum] {
        var seen = Set<String>()
        return tracks.compactMap { track in
            guard seen.insert(track.albumID).inserted else { return nil }
            return model.album(id: track.albumID)
        }
    }

    @MainActor
    private static func topArtists(recentTracks: [MusicTrack], contexts: [SpotifyHomeItem], model: PhoneAppModel) -> [MusicArtist] {
        var ordered: [MusicArtist] = []
        var seen = Set<String>()

        func append(_ artist: MusicArtist?) {
            guard let artist, seen.insert(artist.id).inserted else { return }
            ordered.append(artist)
        }

        for item in contexts {
            if case .artist(let artist) = item { append(artist) }
        }
        for track in recentTracks {
            append(model.album(id: track.albumID).flatMap { model.artist(id: $0.artistID) })
        }
        for id in (model.userState.followedArtistIDs ?? []).sorted() {
            append(model.artist(id: id))
        }
        if ordered.count < 6 {
            for artist in model.catalog.artists.sorted(by: { $0.albumIDs.count > $1.albumIDs.count }) {
                append(artist)
                if ordered.count >= 12 { break }
            }
        }
        return Array(ordered.prefix(12))
    }

    /// The newest release among the artists you listen to most.
    @MainActor
    private static func latestRelease(from artists: [MusicArtist], model: PhoneAppModel) -> (artist: MusicArtist, album: MusicAlbum)? {
        var best: (artist: MusicArtist, album: MusicAlbum)?
        for artist in artists.prefix(6) {
            for album in model.releases(for: artist) where album.artworkTrackID != nil {
                guard let year = album.year else { continue }
                if year > (best?.album.year ?? .min) { best = (artist, album) }
            }
        }
        return best
    }
}
