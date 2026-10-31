import SwiftUI

enum SpotifyLibraryFilter: String, CaseIterable, Identifiable {
    case playlists = "Playlists"
    case albums = "Albums"
    case artists = "Artists"
    case downloaded = "Downloaded"
    case songs = "Songs"
    var id: String { rawValue }
}

enum SpotifyLibrarySort: String, CaseIterable {
    case recents = "Recents"
    case recentlyAdded = "Recently added"
    case alphabetical = "Alphabetical"
    case creator = "Creator"
}

/// One tile in Your Library. Spotify mixes all kinds in a single list.
enum SpotifyLibraryItem: Identifiable, Hashable {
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
}

struct SpotifyLibraryScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @State private var filter: SpotifyLibraryFilter?
    @State private var sort: SpotifyLibrarySort = .recents
    @State private var search = ""
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    @AppStorage(AppearanceKeys.libraryLayout) private var libraryLayout = PrettifyLibraryLayout.grid.rawValue

    private let surface = Color(red: 0.07, green: 0.07, blue: 0.07)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .topLeading), count: 3)
    private var isGrid: Bool { libraryLayout != PrettifyLibraryLayout.list.rawValue }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                header
                if searching { searchField }
                chips
            }
            .padding(.top, 8)
            .padding(.bottom, 10)
            .background(surface)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if searching, !search.trimmingCharacters(in: .whitespaces).isEmpty {
                        SpotifyLibrarySearchResults(query: search)
                    } else if filter == .songs {
                        songs
                    } else {
                        sortBar
                        items
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(surface.ignoresSafeArea())
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { model.sidebarPresented = true } label: {
                SpotifyProfileAvatar(profile: model.userState.profile, size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Account")
            Text("Your Library")
                .prettifyTitle(24)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer()
            Button {
                withAnimation(.easeOut(duration: 0.2)) { searching.toggle() }
                if searching { searchFocused = true } else { search = "" }
            } label: {
                Image(systemName: searching ? "xmark" : "magnifyingglass")
                    .font(.system(size: 21, weight: .regular))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(searching ? "Close search" : "Search Your Library")
            Button { model.createSheetPresented = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 25, weight: .light))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Create")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            TextField("", text: $search, prompt: Text("Search Your Library").foregroundStyle(.white.opacity(0.55)))
                .font(PrettifyFont.text(15, weight: .medium))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)
                .submitLabel(.search)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, 16)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if filter != nil {
                    Button { withAnimation(.easeOut(duration: 0.18)) { filter = nil } } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.13), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filter")
                }
                ForEach(visibleFilters) { item in
                    let selected = filter == item
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { filter = selected ? nil : item }
                    } label: {
                        Text(item.rawValue)
                            .font(PrettifyFont.text(14, weight: .semibold))
                            .padding(.horizontal, 15)
                            .frame(height: 34)
                            .background(selected ? PrettifyTheme.accent : Color.white.opacity(0.13), in: Capsule())
                            .foregroundStyle(selected ? .black : .white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    /// Like Spotify, picking a filter hides the others.
    private var visibleFilters: [SpotifyLibraryFilter] {
        if let filter { return [filter] }
        return SpotifyLibraryFilter.allCases
    }

    private var sortBar: some View {
        HStack {
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(SpotifyLibrarySort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 13, weight: .bold))
                    Text(sort.rawValue)
                        .font(PrettifyFont.text(14, weight: .semibold))
                }
                .foregroundStyle(.white)
            }
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    libraryLayout = isGrid ? PrettifyLibraryLayout.list.rawValue : PrettifyLibraryLayout.grid.rawValue
                }
            } label: {
                Image(systemName: isGrid ? "list.bullet" : "square.grid.2x2")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isGrid ? "Show as list" : "Show as grid")
        }
    }

    @ViewBuilder
    private var items: some View {
        let entries = libraryItems
        if entries.isEmpty {
            ContentUnavailableView(
                "Nothing here yet",
                systemImage: "books.vertical",
                description: Text(emptyMessage)
            )
            .padding(.top, 60)
        } else if isGrid {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                ForEach(entries) { item in
                    SpotifyLibraryLink(item: item) { SpotifyLibraryCell(item: item) }
                }
            }
        } else {
            LazyVStack(spacing: 4) {
                ForEach(entries) { item in
                    SpotifyLibraryLink(item: item) { SpotifyLibraryRow(item: item) }
                }
            }
        }
    }

    private var emptyMessage: String {
        switch filter {
        case .albums: return "Albums you add to Your Library show up here."
        case .artists: return "Follow artists to keep them close."
        case .downloaded: return "Download playlists or albums to listen without your Mac."
        default: return "Create a playlist or like a song to get started."
        }
    }

    @ViewBuilder
    private var songs: some View {
        let tracks = model.catalog.tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        LazyVStack(spacing: 0) {
            ForEach(tracks) { track in
                SpotifyTrackRow(track: track, queue: tracks, showArtwork: true)
            }
        }
    }

    private var libraryItems: [SpotifyLibraryItem] {
        let state = model.userState
        var entries: [SpotifyLibraryItem] = []
        let savedAlbums = state.savedAlbumIDs ?? []
        let followed = state.followedArtistIDs ?? []

        if filter == nil || filter == .playlists || (filter == .downloaded && state.likedSongsDownloaded) {
            entries.append(.liked)
        }
        if filter == nil || filter == .playlists || filter == .downloaded {
            entries += state.playlists
                .filter { filter != .downloaded || $0.isDownloaded }
                .map(SpotifyLibraryItem.playlist)
        }
        if filter == nil || filter == .albums || filter == .downloaded {
            entries += model.catalog.albums
                .filter { savedAlbums.contains($0.id) }
                .filter { filter != .downloaded || isDownloaded($0) }
                .map(SpotifyLibraryItem.album)
        }
        if filter == nil || filter == .artists {
            entries += model.catalog.artists.filter { followed.contains($0.id) }.map(SpotifyLibraryItem.artist)
        }
        return sorted(entries)
    }

    private func isDownloaded(_ album: MusicAlbum) -> Bool {
        !album.trackIDs.isEmpty && album.trackIDs.allSatisfy(model.downloadedTrackIDs.contains)
    }

    /// Pinned items stay on top in every order, as in Spotify.
    private func sorted(_ entries: [SpotifyLibraryItem]) -> [SpotifyLibraryItem] {
        let pinned = entries.filter(isPinned)
        let rest = entries.filter { !isPinned($0) }
        return pinned.sorted(by: order) + rest.sorted(by: order)
    }

    private func order(_ lhs: SpotifyLibraryItem, _ rhs: SpotifyLibraryItem) -> Bool {
        switch sort {
        case .recents:
            let left = recency(lhs), right = recency(rhs)
            return left == right ? alphabetical(lhs, rhs) : left > right
        case .recentlyAdded:
            let left = added(lhs), right = added(rhs)
            return left == right ? alphabetical(lhs, rhs) : left > right
        case .alphabetical:
            return alphabetical(lhs, rhs)
        case .creator:
            let comparison = creator(lhs).localizedStandardCompare(creator(rhs))
            return comparison == .orderedSame ? alphabetical(lhs, rhs) : comparison == .orderedAscending
        }
    }

    private func alphabetical(_ lhs: SpotifyLibraryItem, _ rhs: SpotifyLibraryItem) -> Bool {
        lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    private func isPinned(_ item: SpotifyLibraryItem) -> Bool {
        switch item {
        case .liked: return true
        case .playlist(let playlist): return playlist.isPinned
        default: return false
        }
    }

    /// Last played, or failing that when it entered the library.
    private func recency(_ item: SpotifyLibraryItem) -> Date {
        let played: Date?
        switch item {
        case .liked: played = model.lastPlayed(.liked, id: RecentContext.likedID)
        case .playlist(let playlist): played = model.lastPlayed(.playlist, id: playlist.id.uuidString)
        case .album(let album): played = model.lastPlayed(.album, id: album.id)
        case .artist(let artist): played = model.lastPlayed(.artist, id: artist.id)
        }
        return max(played ?? .distantPast, added(item))
    }

    private func added(_ item: SpotifyLibraryItem) -> Date {
        let state = model.userState
        switch item {
        case .liked: return state.likedTrackChanges?.values.map(\.changedAt).max() ?? .distantPast
        case .playlist(let playlist): return playlist.updatedAt
        case .album(let album): return state.albumSaveChanges?[album.id]?.changedAt ?? .distantPast
        case .artist(let artist): return state.artistFollowChanges?[artist.id]?.changedAt ?? .distantPast
        }
    }

    private func creator(_ item: SpotifyLibraryItem) -> String {
        switch item {
        case .liked, .playlist: return model.userState.profile.nickname
        case .album(let album): return album.artistName
        case .artist(let artist): return artist.name
        }
    }
}

/// Navigation values keep their concrete types so the typed destinations match.
struct SpotifyLibraryLink<Label: View>: View {
    let item: SpotifyLibraryItem
    @ViewBuilder let label: () -> Label

    var body: some View {
        Group {
            switch item {
            case .liked: NavigationLink(value: SpotifyRoute.liked, label: label)
            case .playlist(let playlist): NavigationLink(value: playlist, label: label)
            case .album(let album): NavigationLink(value: album, label: label)
            case .artist(let artist): NavigationLink(value: artist, label: label)
            }
        }
        .buttonStyle(SpotifyPressableCardStyle())
        .accessibilityIdentifier("library.\(item.id)")
    }
}

/// Artwork, title and the "Playlist • owner" line Spotify shows under each tile.
private struct SpotifyLibraryItemDescription: View {
    @EnvironmentObject private var model: PhoneAppModel
    let item: SpotifyLibraryItem
    var size: CGFloat = 13

    var body: some View {
        HStack(spacing: 4) {
            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: size - 2, weight: .semibold))
                    .rotationEffect(.degrees(45))
                    .foregroundStyle(PrettifyTheme.accent)
                    .accessibilityLabel("Pinned")
            }
            if isDownloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: size - 1))
                    .foregroundStyle(PrettifyTheme.accent)
                    .accessibilityLabel("Downloaded")
            }
            Text(subtitle)
                .lineLimit(1)
        }
        .font(PrettifyFont.text(size, weight: .medium))
        .foregroundStyle(PrettifyTheme.subtle)
    }

    private var isPinned: Bool {
        switch item {
        case .liked: return true
        case .playlist(let playlist): return playlist.isPinned
        default: return false
        }
    }

    private var isDownloaded: Bool {
        switch item {
        case .liked: return model.userState.likedSongsDownloaded
        case .playlist(let playlist): return playlist.isDownloaded
        default: return false
        }
    }

    private var subtitle: String {
        let owner = model.userState.profile.nickname
        switch item {
        case .liked: return "Playlist • \(owner)"
        case .playlist: return "Playlist • \(owner)"
        case .album(let album): return "\(album.releaseTypeName) • \(album.artistName)"
        case .artist: return "Artist"
        }
    }
}

struct SpotifyLibraryItemArtwork: View {
    let item: SpotifyLibraryItem

    var body: some View {
        switch item {
        case .liked: SpotifyLikedArtwork()
        case .playlist(let playlist): SpotifyPlaylistArtwork(playlist: playlist)
        case .album(let album): AlbumArtworkView(album: album, cornerRadius: 0, maxPixelSize: 420)
        case .artist(let artist): SpotifyArtistArtwork(artist: artist)
        }
    }
}

private struct SpotifyLibraryCell: View {
    let item: SpotifyLibraryItem

    private var isArtist: Bool {
        if case .artist = item { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { SpotifyLibraryItemArtwork(item: item) }
                .clipShape(isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
            Text(item.title)
                .font(PrettifyFont.text(14, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(.white)
            SpotifyLibraryItemDescription(item: item)
        }
        .contentShape(Rectangle())
    }
}

private struct SpotifyLibraryRow: View {
    let item: SpotifyLibraryItem

    private var isArtist: Bool {
        if case .artist = item { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 13) {
            SpotifyLibraryItemArtwork(item: item)
                .frame(width: 66, height: 66)
                .clipShape(isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title)
                    .font(PrettifyFont.text(16, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white)
                SpotifyLibraryItemDescription(item: item, size: 14)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 74)
        .contentShape(Rectangle())
    }
}

/// A square tile used outside the library (Browse, Discover) with free-form text.
struct SpotifyLibraryCellView: View {
    let artwork: AnyView
    let title: String
    let subtitle: String
    var circular = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { artwork }
                .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
            Text(title)
                .font(PrettifyFont.text(14, weight: .bold))
                .lineLimit(2)
            Text(subtitle)
                .font(PrettifyFont.text(12, weight: .medium))
                .foregroundStyle(PrettifyTheme.subtle)
                .lineLimit(1)
        }
        .foregroundStyle(.white)
    }
}

private struct SpotifyLibrarySearchResults: View {
    @EnvironmentObject private var model: PhoneAppModel
    let query: String
    @State private var snapshot = SpotifySearchSnapshot.empty

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(snapshot.artists.prefix(5)) { artist in
                NavigationLink(value: artist) {
                    SpotifyLibraryRow(item: .artist(artist))
                }
                .buttonStyle(SpotifyPressableCardStyle())
            }
            ForEach(snapshot.albums.prefix(8)) { album in
                NavigationLink(value: album) {
                    SpotifyLibraryRow(item: .album(album))
                }
                .buttonStyle(SpotifyPressableCardStyle())
            }
            ForEach(snapshot.tracks.prefix(80)) { track in
                SpotifyTrackRow(track: track, queue: snapshot.tracks, showArtwork: true)
            }
            if snapshot.artists.isEmpty && snapshot.albums.isEmpty && snapshot.tracks.isEmpty {
                Text("Nothing found for “\(query)”")
                    .font(PrettifyFont.text(15, weight: .semibold))
                    .foregroundStyle(PrettifyTheme.subtle)
                    .padding(.top, 40)
                    .frame(maxWidth: .infinity)
            }
        }
        .task(id: "\(model.catalog.revision)-\(query)") {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let catalog = model.catalog
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let found = await Task.detached(priority: .userInitiated) {
                guard !text.isEmpty else { return SpotifySearchSnapshot.empty }
                return SpotifySearchSnapshot(
                    artists: Array(catalog.artists.lazy.filter { $0.name.localizedCaseInsensitiveContains(text) }.prefix(5)),
                    albums: Array(catalog.albums.lazy.filter {
                        $0.title.localizedCaseInsensitiveContains(text) || $0.artistName.localizedCaseInsensitiveContains(text)
                    }.prefix(8)),
                    tracks: Array(catalog.tracks.lazy.filter {
                        $0.title.localizedCaseInsensitiveContains(text)
                            || $0.artistNames.joined(separator: " ").localizedCaseInsensitiveContains(text)
                            || $0.albumTitle.localizedCaseInsensitiveContains(text)
                    }.prefix(80))
                )
            }.value
            guard !Task.isCancelled else { return }
            snapshot = found
        }
    }
}
