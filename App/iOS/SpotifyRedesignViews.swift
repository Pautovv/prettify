import SwiftUI
import UIKit
import PhotosUI

struct SpotifyProfileAvatar: View {
    let profile: LocalProfile
    let size: CGFloat

    var body: some View {
        Group {
            if let data = profile.avatarData, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [PrettifyTheme.accent, Color(red: 0.35, green: 0.38, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(String(profile.nickname.prefix(1)).uppercased())
                        .font(PrettifyFont.text(size * 0.4, weight: .heavy))
                        .foregroundStyle(.black.opacity(0.72))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

struct SpotifyPlaylistArtwork: View {
    @EnvironmentObject private var model: PhoneAppModel
    let playlist: MusicPlaylist
    @State private var decodedArtwork: UIImage?

    private var albums: [MusicAlbum] {
        var seen = Set<String>()
        let distinct = model.tracks(in: playlist).compactMap { track -> MusicAlbum? in
            guard seen.insert(track.albumID).inserted else { return nil }
            return model.album(id: track.albumID)
        }
        // A placeholder tile in the middle of a mosaic looks like a bug, so covers
        // that actually exist come first.
        let withArtwork = distinct.filter { $0.artworkTrackID != nil }
        return withArtwork.count >= 4 ? withArtwork : distinct
    }

    var body: some View {
        Group {
            if let image = decodedArtwork {
                Image(uiImage: image).resizable().scaledToFill()
            } else if albums.count >= 4 {
                GeometryReader { proxy in
                    let halfW = proxy.size.width / 2
                    let halfH = proxy.size.height / 2
                    ForEach(Array(albums.prefix(4).enumerated()), id: \.element.id) { index, album in
                        AlbumArtworkView(album: album, cornerRadius: 0)
                            .frame(width: halfW, height: halfH)
                            .position(
                                x: index.isMultiple(of: 2) ? halfW / 2 : halfW * 1.5,
                                y: index < 2 ? halfH / 2 : halfH * 1.5
                            )
                    }
                }
            } else if let album = albums.first {
                AlbumArtworkView(album: album, cornerRadius: 0)
            } else {
                ZStack {
                    LinearGradient(colors: [.purple, PrettifyTheme.accent, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .task(id: playlist.updatedAt) {
            guard let data = playlist.artworkData else {
                decodedArtwork = nil
                return
            }
            decodedArtwork = await Task.detached(priority: .utility) {
                UIImage(data: data)?.preparingForDisplay()
            }.value
        }
    }
}

struct SpotifyLikedArtwork: View {
    var iconSize: CGFloat = 42

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.29, green: 0.08, blue: 0.91), Color(red: 0.64, green: 0.76, blue: 0.95)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "heart.fill")
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(.white)
        }
    }
}

struct SpotifyArtistArtwork: View {
    @EnvironmentObject private var model: PhoneAppModel
    let artist: MusicArtist
    var circular = true
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let albumID = artist.albumIDs.first, let album = model.album(id: albumID) {
                AlbumArtworkView(album: album, cornerRadius: circular ? 999 : 0)
            } else {
                ArtworkPlaceholder(title: artist.name, cornerRadius: circular ? 999 : 0)
            }
        }
        .clipShape(circular ? AnyShape(Circle()) : AnyShape(Rectangle()))
        .contentShape(circular ? AnyShape(Circle()) : AnyShape(Rectangle()))
        .task(id: "\(artist.id)-\(artist.artworkRevision ?? 0)") {
            image = await model.artistArtworkImage(artist: artist)
        }
    }
}

struct SpotifyEmptyLibraryCard: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "macbook.and.iphone")
                .font(.system(size: 44))
                .foregroundStyle(PrettifyTheme.accent)
            Text("Open prettify on your Mac").font(PrettifyFont.text(19, weight: .bold))
            Text("Your library will appear automatically when both devices are on the same Wi-Fi network.")
                .font(PrettifyFont.text(14, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(PrettifyTheme.subtle)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(PrettifyTheme.elevated, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct SpotifyDiscoverScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @State private var query = ""
    @State private var isSearching = false
    @FocusState private var searchFocused: Bool
    @State private var recentSearchKeys: [String] = SpotifyDiscoverScreen.loadRecentSearches()
    @State private var resultFilter: SearchResultFilter = .top
    @State private var searchIndex = SpotifySearchIndex.empty
    @State private var results = SpotifySearchSnapshot.empty

    private let columns = [GridItem(.flexible(), spacing: 13, alignment: .topLeading), GridItem(.flexible(), spacing: 13, alignment: .topLeading)]
    private let surface = Color(red: 0.075, green: 0.075, blue: 0.075)

    private var stories: [DiscoveryStory] {
        if let configured = model.catalog.discoveryStories, !configured.isEmpty { return configured }
        return model.catalog.albums.filter { $0.artworkTrackID != nil }.prefix(6).map {
            DiscoveryStory(id: "album-\($0.id)", title: $0.title, albumID: $0.id)
        }
    }

    /// Only the cards that would actually lead somewhere in this library.
    private var browseCategories: [SpotifyBrowseCategory] {
        SpotifyBrowseCategory.allCases.filter { category in
            switch category {
            case .liked: return !model.likedTracks.isEmpty
            case .downloaded: return !model.downloadedTrackIDs.isEmpty
            case .recentlyPlayed: return !model.recentlyPlayedTrackIDs.isEmpty
            case .artists: return !model.catalog.artists.isEmpty
            default:
                guard let type = category.releaseType else { return false }
                return model.catalog.albums.contains { ($0.releaseType ?? .album) == type }
            }
        }
    }

    /// One cover per card, never the same one twice, like Spotify's category tiles.
    private var browseCovers: [SpotifyBrowseCategory: MusicAlbum] {
        var used = Set<String>()
        var covers: [SpotifyBrowseCategory: MusicAlbum] = [:]
        for category in browseCategories {
            let candidates: [MusicAlbum]
            switch category {
            case .liked:
                candidates = model.likedTracks.prefix(40).compactMap { model.album(id: $0.albumID) }
            case .downloaded:
                candidates = model.catalog.tracks.lazy.filter { model.downloadedTrackIDs.contains($0.id) }
                    .prefix(60).compactMap { model.album(id: $0.albumID) }
            case .recentlyPlayed:
                candidates = model.recentlyPlayedTracks.compactMap { model.album(id: $0.albumID) }
            case .artists:
                candidates = []
            default:
                let type = category.releaseType ?? .album
                candidates = model.catalog.albums.filter { ($0.releaseType ?? .album) == type }
            }
            if let pick = candidates.first(where: { $0.artworkTrackID != nil && !used.contains($0.id) }) {
                used.insert(pick.id)
                covers[category] = pick
            }
        }
        return covers
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            ScrollView(showsIndicators: false) {
                if isSearching {
                    searchResults
                } else {
                    discoverContent
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(surface.ignoresSafeArea())
        .task(id: model.catalog.revision) {
            let catalog = model.catalog
            let built = await Task.detached(priority: .utility) { SpotifySearchIndex(catalog: catalog) }.value
            guard !Task.isCancelled else { return }
            searchIndex = built
            results = built.results(for: query)
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let index = searchIndex
            let value = query
            let found = await Task.detached(priority: .userInitiated) { index.results(for: value) }.value
            guard !Task.isCancelled else { return }
            results = found
        }
        .onChange(of: searchFocused) { _, focused in
            if focused { isSearching = true }
        }
    }

    private var searchHeader: some View {
        VStack(spacing: 14) {
            if !isSearching {
                HStack(spacing: 10) {
                    Button { withAnimation(.easeOut(duration: 0.22)) { model.sidebarPresented = true } } label: {
                        SpotifyProfileAvatar(profile: model.userState.profile, size: 36)
                    }
                    .buttonStyle(.plain)
                    Text("Search")
                        .font(PrettifyFont.text(26, weight: .bold))
                    Spacer()
                }
            }
            HStack(spacing: 10) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .medium))
                    TextField(
                        "",
                        text: $query,
                        prompt: Text("What do you want to listen to?")
                            .foregroundColor(isSearching ? .white.opacity(0.56) : .black.opacity(0.55))
                    )
                        .font(PrettifyFont.text(14, weight: .semibold))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($searchFocused)
                        .submitLabel(.search)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(isSearching ? Color.white : Color.black)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(
                    isSearching ? Color(red: 0.20, green: 0.20, blue: 0.20) : Color.white,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(isSearching ? 0.12 : 0)))
                if isSearching {
                    Button("Cancel") {
                        searchFocused = false
                        query = ""
                        withAnimation(.easeOut(duration: 0.18)) { isSearching = false }
                    }
                    .font(PrettifyFont.text(13, weight: .semibold))
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .background(surface.opacity(0.98))
    }

    private var discoverContent: some View {
        LazyVStack(alignment: .leading, spacing: 21) {
            if !stories.isEmpty {
                Text("Discover something new")
                    .prettifyTitle(22)
                    .padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(stories) { story in
                            if let albumID = story.albumID, let album = model.album(id: albumID) {
                                NavigationLink(value: album) { SpotifyDiscoveryStoryCard(story: story, album: album) }
                                    .buttonStyle(SpotifyPressableCardStyle())
                            } else {
                                Button {
                                    query = story.title
                                    isSearching = true
                                    searchFocused = true
                                } label: { SpotifyDiscoveryStoryCard(story: story, album: nil) }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            Text("Browse all")
                .prettifyTitle(22)
                .padding(.horizontal, 16)
            let covers = browseCovers
            LazyVGrid(columns: columns, alignment: .leading, spacing: 13) {
                ForEach(browseCategories) { category in
                    NavigationLink(value: SpotifyRoute.browse(category)) {
                        SpotifyBrowseCard(category: category, cover: covers[category])
                    }
                    .buttonStyle(SpotifyPressableCardStyle())
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 17)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private var searchResults: some View {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recentSearches
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SearchResultFilter.allCases, id: \.self) { item in
                            let selected = resultFilter == item
                            Button { withAnimation(.easeOut(duration: 0.15)) { resultFilter = item } } label: {
                                Text(item.rawValue)
                                    .font(PrettifyFont.text(14, weight: .semibold))
                                    .padding(.horizontal, 15)
                                    .frame(height: 32)
                                    .background(selected ? PrettifyTheme.accent : Color.white.opacity(0.12), in: Capsule())
                                    .foregroundStyle(selected ? .black : .white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(resultItems) { item in
                        searchRow(item, removable: false)
                    }
                    if resultItems.isEmpty {
                        VStack(spacing: 8) {
                            Text("Couldn't find “\(query)”")
                                .prettifyTitle(20)
                            Text("Try searching again using a different spelling or keyword.")
                                .font(PrettifyFont.text(14, weight: .medium))
                                .foregroundStyle(PrettifyTheme.subtle)
                                .multilineTextAlignment(.center)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                        .padding(.horizontal, 30)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
    }

    private var recentSearches: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Text("Recent searches")
                .prettifyTitle(18)
                .padding(.bottom, 10)
            if recentItems.isEmpty {
                Text("Songs, albums and artists you open from search appear here.")
                    .font(PrettifyFont.text(14, weight: .medium))
                    .foregroundStyle(PrettifyTheme.subtle)
                    .padding(.top, 14)
            }
            ForEach(recentItems) { item in
                searchRow(item, removable: true)
            }
            if !recentItems.isEmpty {
                Button {
                    withAnimation { recentSearchKeys = [] }
                    saveRecentSearches()
                } label: {
                    Text("Clear recent searches")
                        .font(PrettifyFont.text(14, weight: .bold))
                        .padding(.horizontal, 18)
                        .frame(height: 36)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.5)))
                }
                .buttonStyle(SpotifyPressableCardStyle())
                .frame(maxWidth: .infinity)
                .padding(.top, 22)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 28)
    }

    /// One result or recent search: a song plays, an album or artist opens.
    @ViewBuilder
    private func searchRow(_ item: SearchItem, removable: Bool) -> some View {
        HStack(spacing: 4) {
            switch item {
            case .track(let track):
                Button {
                    record(item)
                    let queue = resultItems.compactMap { if case .track(let t) = $0 { return t } else { return nil } }
                    model.play(track, queue: queue.contains(track) ? queue : [track])
                } label: { searchLabel(item) }
                .buttonStyle(SpotifyRowPressStyle())
            case .album(let album):
                NavigationLink(value: album) { searchLabel(item) }
                    .buttonStyle(SpotifyRowPressStyle())
                    .simultaneousGesture(TapGesture().onEnded { record(item) })
            case .artist(let artist):
                NavigationLink(value: artist) { searchLabel(item) }
                    .buttonStyle(SpotifyRowPressStyle())
                    .simultaneousGesture(TapGesture().onEnded { record(item) })
            }
            if removable {
                Button {
                    withAnimation { recentSearchKeys.removeAll { $0 == item.key } }
                    saveRecentSearches()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(PrettifyTheme.subtle)
                        .frame(width: 34, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(item.title) from recent searches")
            } else if case .track(let track) = item {
                SearchTrackMenuButton(track: track)
            }
        }
    }

    private func searchLabel(_ item: SearchItem) -> some View {
        HStack(spacing: 12) {
            Group {
                switch item {
                case .track(let track): TrackArtworkView(track: track, cornerRadius: 3)
                case .album(let album): AlbumArtworkView(album: album, cornerRadius: 3, maxPixelSize: 192)
                case .artist(let artist): SpotifyArtistArtwork(artist: artist)
                }
            }
            .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(PrettifyFont.text(16, weight: .semibold))
                    .foregroundStyle(item.isNowPlaying(model.nowPlayingTrackID) ? PrettifyTheme.accent : .white)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(PrettifyFont.text(14, weight: .medium))
                    .foregroundStyle(PrettifyTheme.subtle)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var recentItems: [SearchItem] {
        recentSearchKeys.compactMap { key in
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "track": return model.track(id: parts[1]).map(SearchItem.track)
            case "album": return model.album(id: parts[1]).map(SearchItem.album)
            case "artist": return model.artist(id: parts[1]).map(SearchItem.artist)
            default: return nil
            }
        }
    }

    /// Spotify mixes kinds: a few artists, then songs, then releases.
    private var resultItems: [SearchItem] {
        let artists = results.artists.prefix(12).map(SearchItem.artist)
        let albums = results.albums.prefix(12).map(SearchItem.album)
        let tracks = results.tracks.prefix(40).map(SearchItem.track)
        switch resultFilter {
        case .top:
            return Array(artists.prefix(2)) + Array(tracks.prefix(6)) + Array(albums.prefix(6))
                + Array(artists.dropFirst(2)) + Array(tracks.dropFirst(6)) + Array(albums.dropFirst(6))
        case .songs: return Array(tracks)
        case .artists: return Array(artists)
        case .albums: return Array(albums)
        }
    }

    private func record(_ item: SearchItem) {
        recentSearchKeys.removeAll { $0 == item.key }
        recentSearchKeys.insert(item.key, at: 0)
        if recentSearchKeys.count > 30 { recentSearchKeys = Array(recentSearchKeys.prefix(30)) }
        saveRecentSearches()
    }

    private func saveRecentSearches() {
        UserDefaults.standard.set(recentSearchKeys, forKey: Self.recentSearchesKey)
    }

    static let recentSearchesKey = "prettify.recentSearches"

    /// Recent searches used to hold song IDs only; keep them when upgrading.
    static func loadRecentSearches() -> [String] {
        let defaults = UserDefaults.standard
        if let stored = defaults.stringArray(forKey: recentSearchesKey) { return stored }
        return (defaults.stringArray(forKey: "prettify.recentSearchTrackIDs") ?? []).map { "track:\($0)" }
    }
}

private enum SearchResultFilter: String, CaseIterable {
    case top = "Top"
    case songs = "Songs"
    case artists = "Artists"
    case albums = "Albums"
}

private enum SearchItem: Identifiable {
    case track(MusicTrack)
    case album(MusicAlbum)
    case artist(MusicArtist)

    var key: String {
        switch self {
        case .track(let track): return "track:\(track.id)"
        case .album(let album): return "album:\(album.id)"
        case .artist(let artist): return "artist:\(artist.id)"
        }
    }

    var id: String { key }

    var title: String {
        switch self {
        case .track(let track): return track.title
        case .album(let album): return album.title
        case .artist(let artist): return artist.name
        }
    }

    var subtitle: String {
        switch self {
        case .track(let track): return "Song • \(track.artistNames.joined(separator: ", "))"
        case .album(let album): return "\(album.releaseTypeName) • \(album.artistName)"
        case .artist: return "Artist"
        }
    }

    func isNowPlaying(_ trackID: String?) -> Bool {
        if case .track(let track) = self { return track.id == trackID }
        return false
    }
}

private struct SearchTrackMenuButton: View {
    let track: MusicTrack
    @State private var showingActions = false

    var body: some View {
        Button { showingActions = true } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.white.opacity(0.64))
                .frame(width: 36, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More options for \(track.title)")
        .sheet(isPresented: $showingActions) { SpotifyTrackActionsSheet(track: track) }
    }
}

private struct SpotifyDiscoveryStoryCard: View {
    let story: DiscoveryStory
    let album: MusicAlbum?
    @State private var image: UIImage?
    @State private var zoomed = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let album {
                    AlbumArtworkView(album: album, cornerRadius: 0)
                } else {
                    LinearGradient(colors: [Color.purple, Color.blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .frame(width: 151, height: 210)
            .scaleEffect(zoomed ? 1.06 : 1)
            .saturation(1.18)
            .contrast(1.08)
            LinearGradient(colors: [.white.opacity(0.08), .clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
            Text(story.title)
                .font(PrettifyFont.text(14, weight: .bold))
                .lineLimit(2)
                .shadow(color: .black.opacity(0.9), radius: 5, y: 2)
                .padding(12)
        }
        .foregroundStyle(.white)
        .frame(width: 151, height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
        .task(id: story.id) {
            if let data = story.imageData {
                image = await Task.detached(priority: .utility) { UIImage(data: data) }.value
            }
        }
        .onAppear {
            guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { zoomed = true }
        }
        .onDisappear {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { zoomed = false }
        }
    }
}
