import SwiftUI

enum MacRoute: Hashable {
    case home
    case search
    case album(String)
    case artist(String)
    case playlist(UUID)
    case liked
    case grid(MacGridKind)
    case settings
}

enum MacGridKind: Hashable {
    case recentlyAdded
    case singles
    case artists
    case playlists
    case genre(String)

    var title: String {
        switch self {
        case .recentlyAdded: return "Recently added"
        case .singles: return "Singles and EPs"
        case .artists: return "Artists"
        case .playlists: return "Your playlists"
        case .genre(let name): return name
        }
    }
}

/// What the right-hand edit panel is showing.
enum MacEditTarget: Hashable {
    case artist(String)
    case album(String)
    case track(String)
    case playlist(UUID)
}

/// Browser-style history for the main panel, like Spotify's back and forward arrows.
@MainActor
final class MacRouter: ObservableObject {
    @Published private(set) var route: MacRoute = .home
    @Published private(set) var backStack: [MacRoute] = []
    @Published private(set) var forwardStack: [MacRoute] = []
    @Published var searchText = ""
    @Published private(set) var editing: MacEditTarget?
    @Published var searchFocusRequest = 0
    /// Set by the open editor so switching away can ask before typed changes are lost.
    @Published var editorIsDirty = false
    @Published var pendingEditorChange: PendingEditorChange?

    enum PendingEditorChange: Equatable {
        case switchTo(MacEditTarget)
        case close
    }

    init(route: MacRoute = .home, editing: MacEditTarget? = nil) {
        self.route = route
        self.editing = editing
    }

    func open(_ next: MacRoute) {
        guard next != route else { return }
        backStack.append(route)
        if backStack.count > 60 { backStack.removeFirst() }
        forwardStack.removeAll()
        route = next
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(route)
        route = previous
    }

    /// Leaves a page whose item was just deleted.
    func leave() {
        if backStack.isEmpty { open(.home) } else { goBack() }
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(route)
        route = next
    }

    func edit(_ target: MacEditTarget) {
        guard target != editing else { return }
        guard !editorIsDirty else {
            pendingEditorChange = .switchTo(target)
            return
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { editing = target }
    }

    /// `force` is for when the edited item no longer exists, so there is nothing left to save.
    func closeEditor(force: Bool = false) {
        guard editing != nil else { return }
        guard force || !editorIsDirty else {
            pendingEditorChange = .close
            return
        }
        editorIsDirty = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { editing = nil }
    }

    func discardAndApplyPendingChange() {
        guard let change = pendingEditorChange else { return }
        pendingEditorChange = nil
        editorIsDirty = false
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            switch change {
            case .switchTo(let target): editing = target
            case .close: editing = nil
            }
        }
    }
}

struct MacRootView: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter

    var body: some View {
        VStack(spacing: 0) {
            MacTopBar(server: model.server)
            HStack(spacing: 8) {
                MacLibraryPanel(server: model.server)
                    .frame(width: 300)
                MacMainPanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let target = router.editing {
                    MacEditorPanel(target: target, server: model.server)
                        .frame(width: 390)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .background(MacPalette.window)
        .font(PrettifyFont.text(14, weight: .medium))
        .foregroundStyle(.white)
        .tint(PrettifyTheme.accent)
        .onChange(of: model.library.catalog.revision) { _, _ in
            dropMissingEditTarget()
        }
        .alert(
            "Discard unsaved changes?",
            isPresented: Binding(get: { router.pendingEditorChange != nil }, set: { if !$0 { router.pendingEditorChange = nil } })
        ) {
            Button("Keep editing", role: .cancel) {}
            Button("Discard", role: .destructive) { router.discardAndApplyPendingChange() }
        } message: {
            Text("Your edits to these details haven't been saved yet.")
        }
    }

    private func dropMissingEditTarget() {
        guard let target = router.editing else { return }
        let exists: Bool
        switch target {
        case .artist(let id): exists = model.index.artists[id] != nil
        case .album(let id): exists = model.index.albums[id] != nil
        case .track(let id): exists = model.index.tracks[id] != nil
        case .playlist: exists = true
        }
        if !exists { router.closeEditor(force: true) }
    }
}

// MARK: - Top bar

private struct MacTopBar: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    @ObservedObject var server: LibraryServer
    @FocusState private var searchFocused: Bool
    @State private var searchHovered = false

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                // Room for the window's traffic lights.
                Color.clear.frame(width: 70, height: 1)
                Button(action: router.goBack) { Image(systemName: "chevron.left") }
                    .buttonStyle(MacCircleButtonStyle(size: 32))
                    .disabled(router.backStack.isEmpty)
                    .help("Go back")
                Button(action: router.goForward) { Image(systemName: "chevron.right") }
                    .buttonStyle(MacCircleButtonStyle(size: 32))
                    .disabled(router.forwardStack.isEmpty)
                    .help("Go forward")
                Spacer(minLength: 0)
                MacServerButton(status: server.status)
                Button { model.rescan() } label: {
                    if model.isScanning {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(MacCircleButtonStyle(size: 32, filled: false))
                .disabled(model.isScanning)
                .help(model.isScanning ? "Reading your music folder…" : "Rescan music folder")
                Button { router.open(.settings) } label: {
                    MacProfileAvatar(profile: server.userState.profile)
                        .frame(width: 32, height: 32)
                        .padding(8)
                        .background(Circle().fill(Color(white: 0.12)))
                }
                .buttonStyle(MacPressableStyle())
                .help("Settings")
            }

            HStack(spacing: 8) {
                Button { router.open(.home) } label: {
                    Image(systemName: router.route == .home ? "house.fill" : "house")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(Color(white: 0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(MacPressableStyle())
                .help("Home")
                searchPill
            }
            .frame(maxWidth: 560)
        }
        .padding(.horizontal, 8)
        .frame(height: 64)
        .background {
            MacPalette.window.gesture(WindowDragGesture())
        }
        .background {
            Button("") {
                searchFocused = true
            }
            .keyboardShortcut("k", modifiers: .command)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .onChange(of: router.searchText) { _, text in
            if !text.isEmpty, router.route != .search { router.open(.search) }
        }
        .onChange(of: router.searchFocusRequest) { _, _ in searchFocused = true }
    }

    private var searchPill: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(searchFocused ? .white : MacPalette.subtle)
            TextField("", text: $router.searchText, prompt: Text("What do you want to find?").foregroundStyle(MacPalette.subtle))
                .textFieldStyle(.plain)
                .font(PrettifyFont.text(15, weight: .medium))
                .focused($searchFocused)
                .onSubmit { router.open(.search) }
            if !router.searchText.isEmpty {
                Button { router.searchText = "" } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MacPalette.subtle)
                }
                .buttonStyle(.plain)
            }
            Rectangle()
                .fill(MacPalette.subtle.opacity(0.6))
                .frame(width: 1, height: 24)
            Button { router.open(.search) } label: {
                Image(systemName: router.route == .search ? "square.grid.2x2.fill" : "square.grid.2x2")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(router.route == .search ? .white : MacPalette.subtle)
            }
            .buttonStyle(.plain)
            .help("Browse")
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .frame(maxWidth: 474)
        .background(Capsule().fill(Color(white: searchHovered ? 0.17 : 0.12)))
        .overlay(Capsule().strokeBorder(searchFocused ? Color.white : Color.white.opacity(searchHovered ? 0.1 : 0), lineWidth: searchFocused ? 2 : 1))
        .contentShape(Capsule())
        .onHover { searchHovered = $0 }
        .onTapGesture { searchFocused = true }
        .animation(.easeOut(duration: 0.12), value: searchHovered)
    }
}

/// A quiet indicator of the iPhone server; details live in Settings.
private struct MacServerButton: View {
    @EnvironmentObject private var router: MacRouter
    let status: LibraryServer.Status

    var body: some View {
        Button { router.open(.settings) } label: {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(ServerStatusLabel.color(for: status))
                        .frame(width: 7, height: 7)
                        .offset(x: 4, y: -2)
                }
        }
        .buttonStyle(MacCircleButtonStyle(size: 32, filled: false))
        .help(ServerStatusLabel.label(for: status))
    }
}

struct MacProfileAvatar: View {
    let profile: LocalProfile

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Circle().fill(Color(red: 0.96, green: 0.45, blue: 0.29))
                if let data = profile.avatarData {
                    MacDataArtwork(data: data, cacheKey: "avatar-\(MacImageDecoding.fingerprint(data))", cornerRadius: 0, maxPixelSize: 160)
                        .clipShape(Circle())
                } else {
                    Text(String(profile.nickname.prefix(1)).uppercased())
                        .font(PrettifyFont.text(proxy.size.width * 0.45, weight: .bold))
                        .foregroundStyle(.black)
                }
            }
        }
    }
}

struct ServerStatusLabel: View {
    let status: LibraryServer.Status

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Self.color(for: status))
                .frame(width: 8, height: 8)
            Text(Self.label(for: status))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    static func color(for status: LibraryServer.Status) -> Color {
        switch status {
        case .ready: return PrettifyTheme.accent
        case .failed: return .red
        case .starting: return .orange
        case .stopped: return .secondary
        }
    }

    static func label(for status: LibraryServer.Status) -> String {
        switch status {
        case .ready: return "iPhone hub is active"
        case .failed(let message): return "Error: \(message)"
        case .starting: return "Starting server…"
        case .stopped: return "Server stopped"
        }
    }
}

// MARK: - Your Library

private enum MacLibraryFilter: String, CaseIterable, Identifiable {
    case playlists = "Playlists"
    case albums = "Albums"
    case artists = "Artists"

    var id: String { rawValue }
}

private enum MacLibrarySort: String, CaseIterable, Identifiable {
    case recentlyAdded = "Recently added"
    case alphabetical = "Alphabetical"
    case creator = "Creator"

    var id: String { rawValue }
}

private enum MacLibraryItem: Identifiable {
    case liked(Int)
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

    var creator: String {
        switch self {
        case .liked, .playlist: return ""
        case .album(let album): return album.artistName
        case .artist(let artist): return artist.sortName
        }
    }

    var route: MacRoute {
        switch self {
        case .liked: return .liked
        case .playlist(let playlist): return .playlist(playlist.id)
        case .album(let album): return .album(album.id)
        case .artist(let artist): return .artist(artist.id)
        }
    }
}

private struct MacLibraryPanel: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    @ObservedObject var server: LibraryServer
    @State private var filter: MacLibraryFilter?
    @State private var searchOpen = false
    @State private var query = ""
    @AppStorage("prettify.mac.librarySort") private var sortRaw = MacLibrarySort.recentlyAdded.rawValue
    @FocusState private var queryFocused: Bool

    private var sort: MacLibrarySort { MacLibrarySort(rawValue: sortRaw) ?? .recentlyAdded }

    private var items: [MacLibraryItem] {
        let state = server.userState
        var result: [MacLibraryItem] = []
        let showPlaylists = filter == nil || filter == .playlists
        if showPlaylists {
            let playlists = state.playlists.sorted {
                $0.isPinned != $1.isPinned ? $0.isPinned : $0.createdAt > $1.createdAt
            }
            result += playlists.map(MacLibraryItem.playlist)
        }
        if filter == nil || filter == .albums {
            result += model.index.recentlyAdded.map(MacLibraryItem.album)
        }
        if filter == nil || filter == .artists {
            result += model.library.catalog.artists
                .sorted { $0.sortName.localizedStandardCompare($1.sortName) == .orderedAscending }
                .map(MacLibraryItem.artist)
        }

        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed) || $0.creator.localizedCaseInsensitiveContains(trimmed)
            }
        }
        switch sort {
        case .recentlyAdded: break
        case .alphabetical:
            result.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .creator:
            result.sort { $0.creator.localizedStandardCompare($1.creator) == .orderedAscending }
        }
        if showPlaylists, trimmed.isEmpty || "Liked Songs".localizedCaseInsensitiveContains(trimmed) {
            result.insert(.liked(state.likedTrackIDs.count), at: 0)
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            chips
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    searchAndSort
                    ForEach(items) { item in
                        Button { router.open(item.route) } label: {
                            row(for: item)
                        }
                        .buttonStyle(MacPressableStyle(scale: 0.99))
                        .contextMenu { contextMenu(for: item) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
        }
        .background(MacPalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Your Library")
                .font(PrettifyFont.text(16, weight: .bold))
            Spacer()
            Menu {
                Button { createPlaylist() } label: { Label("Playlist", systemImage: "music.note.list") }
                Button { createAlbum() } label: { Label("Album", systemImage: "square.stack") }
                Button { createArtist() } label: { Label("Artist", systemImage: "music.mic") }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .bold))
                    Text("Create").font(PrettifyFont.text(14, weight: .bold))
                }
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(Capsule().fill(Color(white: 0.12)))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: 56)
    }

    private var chips: some View {
        HStack(spacing: 8) {
            if filter != nil {
                Button { withAnimation(.easeOut(duration: 0.15)) { filter = nil } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color(white: 0.16)))
                }
                .buttonStyle(MacPressableStyle())
            }
            ForEach(MacLibraryFilter.allCases) { option in
                if filter == nil || filter == option {
                    Button { withAnimation(.easeOut(duration: 0.15)) { filter = option } } label: {
                        Text(option.rawValue)
                    }
                    .buttonStyle(MacChipStyle(isSelected: filter == option))
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var searchAndSort: some View {
        HStack(spacing: 4) {
            if searchOpen {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(MacPalette.subtle)
                    TextField("", text: $query, prompt: Text("Search in Your Library").foregroundStyle(MacPalette.subtle))
                        .textFieldStyle(.plain)
                        .font(PrettifyFont.text(13, weight: .medium))
                        .focused($queryFocused)
                        .onExitCommand { closeSearch() }
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.16)))
                .frame(maxWidth: 190)
            } else {
                Button {
                    searchOpen = true
                    queryFocused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(MacCircleButtonStyle(size: 32, filled: false))
                .help("Search in Your Library")
            }
            Spacer()
            Menu {
                Picker("Sort by", selection: $sortRaw) {
                    ForEach(MacLibrarySort.allCases) { option in Text(option.rawValue).tag(option.rawValue) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Text(sort.rawValue).font(PrettifyFont.text(13, weight: .medium))
                    Image(systemName: "list.bullet").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(MacPalette.subtle)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func closeSearch() {
        query = ""
        searchOpen = false
    }

    private func isCurrent(_ item: MacLibraryItem) -> Bool {
        item.route == router.route
    }

    @ViewBuilder
    private func row(for item: MacLibraryItem) -> some View {
        switch item {
        case .liked(let count):
            MacLibraryRow(title: item.title, subtitle: "Playlist • \(count) songs", isPinned: true, isCurrent: isCurrent(item)) {
                MacLikedSongsArtwork()
            }
        case .playlist(let playlist):
            MacLibraryRow(title: playlist.name, subtitle: "Playlist • \(server.userState.profile.nickname)", isPinned: playlist.isPinned, isCurrent: isCurrent(item)) {
                MacPlaylistArtwork(playlist: playlist, maxPixelSize: 160)
            }
        case .album(let album):
            MacLibraryRow(title: album.title, subtitle: "\(album.releaseTypeName) • \(album.artistName)", isPinned: false, isCurrent: isCurrent(item)) {
                MacAlbumArtwork(album: album, maxPixelSize: 160)
            }
        case .artist(let artist):
            MacLibraryRow(title: artist.name, subtitle: "Artist", isPinned: false, isCurrent: isCurrent(item), circular: true) {
                MacArtistArtwork(artist: artist, maxPixelSize: 160)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for item: MacLibraryItem) -> some View {
        switch item {
        case .liked:
            EmptyView()
        case .playlist(let playlist):
            Button("Edit details") { router.edit(.playlist(playlist.id)) }
            Button(playlist.isPinned ? "Unpin playlist" : "Pin playlist") {
                var updated = playlist
                updated.isPinned.toggle()
                model.updatePlaylist(updated)
            }
            Divider()
            Button("Delete", role: .destructive) { model.deletePlaylist(id: playlist.id) }
        case .album(let album):
            Button("Edit details") { router.edit(.album(album.id)) }
            Button("Change cover…") {
                if let data = model.chooseImage() { model.setAlbumArtwork(data, albumID: album.id) }
            }
            Button("Go to artist") { router.open(.artist(album.artistID)) }
        case .artist(let artist):
            Button("Edit details") { router.edit(.artist(artist.id)) }
            Button("Change photo…") {
                if let data = model.chooseImage() { model.setArtistArtwork(data, artistID: artist.id) }
            }
        }
    }

    private func createPlaylist() {
        let id = model.createPlaylist()
        router.open(.playlist(id))
        router.edit(.playlist(id))
    }

    private func createAlbum() {
        let artistID = model.library.catalog.artists.first?.id ?? model.createArtist()
        guard let id = model.createAlbum(artistID: artistID) else { return }
        router.open(.album(id))
        router.edit(.album(id))
    }

    private func createArtist() {
        let id = model.createArtist()
        router.open(.artist(id))
        router.edit(.artist(id))
    }
}

private struct MacLibraryRow<Artwork: View>: View {
    let title: String
    let subtitle: String
    let isPinned: Bool
    let isCurrent: Bool
    var circular = false
    @ViewBuilder let artwork: () -> Artwork

    var body: some View {
        HStack(spacing: 12) {
            artwork()
                .frame(width: 48, height: 48)
                .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(PrettifyFont.text(15, weight: .medium))
                    .foregroundStyle(isCurrent ? PrettifyTheme.accent : .white)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PrettifyTheme.accent)
                            .rotationEffect(.degrees(45))
                    }
                    Text(subtitle)
                        .font(PrettifyFont.text(13, weight: .medium))
                        .foregroundStyle(MacPalette.subtle)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .contentShape(Rectangle())
        .macHoverRow(selected: isCurrent)
    }
}

// MARK: - Main panel

private struct MacMainPanel: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter

    var body: some View {
        ZStack(alignment: .bottom) {
            MacPalette.panel
            page
                .id(router.route)
                .transition(.opacity)
            if let error = model.lastError {
                MacToast(text: error) { model.clearError() }
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(.easeOut(duration: 0.16), value: router.route)
        .animation(.easeOut(duration: 0.2), value: model.lastError)
    }

    @ViewBuilder
    private var page: some View {
        switch router.route {
        case .home: MacHomePage()
        case .search: MacSearchPage()
        case .album(let id): MacAlbumPage(albumID: id)
        case .artist(let id): MacArtistPage(artistID: id)
        case .playlist(let id): MacPlaylistPage(playlistID: id, server: model.server)
        case .liked: MacLikedSongsPage(server: model.server)
        case .grid(let kind): MacGridPage(kind: kind, server: model.server)
        case .settings: MacSettingsPage(server: model.server)
        }
    }
}

/// Spotify's blue notification pill.
private struct MacToast: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .font(PrettifyFont.text(14, weight: .semibold))
                .lineLimit(2)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.18, green: 0.47, blue: 0.82)))
        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
        .frame(maxWidth: 520)
    }
}
