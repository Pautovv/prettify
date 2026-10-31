import SwiftUI
import UIKit

enum SpotifyRoute: Hashable {
    case profile
    case liked
    case browse(SpotifyBrowseCategory)
    case settings
    case settingsPage(SpotifySettingsPage)
    case recents
    case stats
}

private struct PrettifyChromeInsetEnabledKey: EnvironmentKey {
    static let defaultValue = false
}

private struct PrettifyTabIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// True inside the tabs, where the mini player and tab bar float over content.
    var prettifyChromeInsetEnabled: Bool {
        get { self[PrettifyChromeInsetEnabledKey.self] }
        set { self[PrettifyChromeInsetEnabledKey.self] = newValue }
    }

    /// False for the tabs kept alive in the background.
    var prettifyTabIsActive: Bool {
        get { self[PrettifyTabIsActiveKey.self] }
        set { self[PrettifyTabIsActiveKey.self] = newValue }
    }
}

/// Reserves the space the mini player and tab bar cover, so every list can scroll its
/// last row clear of them. Applied to each screen rather than to the container: a
/// safe-area inset on a container does not reliably reach a navigation stack's pages.
private struct PrettifyChromeInset: ViewModifier {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.prettifyChromeInsetEnabled) private var enabled
    @Environment(\.prettifyTabIsActive) private var tabIsActive

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: enabled ? PrettifyChrome.height(miniPlayerVisible: model.isMiniPlayerVisible) : 0)
                .allowsHitTesting(false)
        }
        // Hiding the stack itself does not reach pages inside it, so every page
        // of a background tab hides itself from VoiceOver.
        .accessibilityHidden(!tabIsActive)
    }
}

extension View {
    func prettifyChromeInset() -> some View {
        modifier(PrettifyChromeInset())
    }

    func spotifyDestinations() -> some View {
        navigationDestination(for: SpotifyRoute.self) { route in
            Group {
                switch route {
                case .profile: SpotifyProfileScreen()
                case .liked: SpotifyLikedSongsScreen()
                case .browse(let category): SpotifyBrowseScreen(category: category)
                case .settings: SpotifySettingsScreen()
                case .settingsPage(let page): SpotifySettingsPageScreen(page: page)
                case .recents: SpotifyRecentsScreen()
                case .stats: SpotifyListeningStatsScreen()
                }
            }
            .prettifyChromeInset()
        }
        .navigationDestination(for: MusicArtist.self) { SpotifyArtistScreen(artist: $0).prettifyChromeInset() }
        .navigationDestination(for: MusicAlbum.self) { SpotifyAlbumScreen(album: $0).prettifyChromeInset() }
        .navigationDestination(for: MusicPlaylist.self) { SpotifyPlaylistScreen(playlistID: $0.id).prettifyChromeInset() }
    }
}

struct PrettifyRedesignRootView: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var homePath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var loadedTabs: Set<AppTab> = [.home]
    @State private var sidebarDrag: CGFloat = 0
    @AppStorage(AppearanceKeys.surface) private var surface = PrettifySurfaceOption.pureBlack.rawValue

    private var surfaceColor: Color { PrettifySurfaceOption(rawValue: surface)?.color ?? .black }

    var body: some View {
        GeometryReader { proxy in
            let sidebarWidth = min(proxy.size.width * 0.86, 360)
            let progress = model.sidebarPresented ? max(0, 1 - sidebarDrag / sidebarWidth) : 0
            ZStack(alignment: .topLeading) {
                SpotifyAccountSidebar(open: openFromSidebar)
                    .frame(width: sidebarWidth)
                    .offset(x: -sidebarWidth * 0.25 * (1 - progress))
                    .opacity(progress)
                    .accessibilityHidden(!model.sidebarPresented)

                main
                    .overlay {
                        // Spotify slides the app aside and dims what is left visible.
                        Color.black
                            .opacity(0.55 * progress)
                            .ignoresSafeArea()
                            .allowsHitTesting(model.sidebarPresented)
                            .onTapGesture { closeSidebar() }
                    }
                    .offset(x: sidebarWidth * progress)
                    .gesture(sidebarCloseGesture(width: sidebarWidth), including: model.sidebarPresented ? .all : .subviews)
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.9), value: model.sidebarPresented)
        }
        .background(Color(red: 0.07, green: 0.07, blue: 0.07).ignoresSafeArea())
        .fullScreenCover(isPresented: $model.playerPresented) {
            NowPlayingView(player: model.player)
                .environmentObject(model)
        }
        .sheet(isPresented: $model.createSheetPresented) {
            SpotifyCreateSheet { playlist in openPlaylistInLibrary(playlist) }
                .environmentObject(model)
        }
        .alert("Playback couldn't start", isPresented: Binding(
            get: { model.playbackErrorMessage != nil },
            set: { if !$0 { model.dismissPlaybackError() } }
        )) {
            Button("OK") { model.dismissPlaybackError() }
        } message: {
            Text(model.playbackErrorMessage ?? "Please try again.")
        }
        .onChange(of: model.selectedTab) { _, tab in loadedTabs.insert(tab) }
        .onChange(of: model.navigationRequest) { _, request in
            guard let request else { return }
            let path = path(for: model.selectedTab)
            switch request.destination {
            case .album(let album): path.wrappedValue.append(album)
            case .artist(let artist): path.wrappedValue.append(artist)
            case .playlist(let playlist): path.wrappedValue.append(playlist)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.handleForeground()
            } else if phase == .background {
                model.handleBackground()
            }
        }
        .onAppear {
            #if DEBUG
            openPreviewFromLaunchArguments()
            #endif
        }
    }

    private var main: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                tabStack(.home, path: $homePath) { SpotifyRecentHomeScreen() }
                tabStack(.search, path: $searchPath) { SpotifyDiscoverScreen() }
                tabStack(.library, path: $libraryPath) { SpotifyLibraryScreen() }
            }
            .environment(\.prettifyChromeInsetEnabled, true)

            bottomChrome
        }
        .background(surfaceColor.ignoresSafeArea())
        .animation(.easeOut(duration: 0.25), value: model.isMiniPlayerVisible)
    }

    @ViewBuilder
    private func tabStack<Root: View>(_ tab: AppTab, path: Binding<NavigationPath>,
                                      @ViewBuilder root: () -> Root) -> some View {
        if loadedTabs.contains(tab) || model.selectedTab == tab {
            let isSelected = model.selectedTab == tab
            NavigationStack(path: path) {
                root()
                    .prettifyChromeInset()
                    .toolbar(.hidden, for: .navigationBar)
                    .spotifyDestinations()
            }
            .environment(\.prettifyTabIsActive, isSelected)
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(isSelected)
            .accessibilityHidden(!isSelected)
            .zIndex(isSelected ? 1 : 0)
        }
    }

    private var bottomChrome: some View {
        VStack(spacing: PrettifyChrome.miniPlayerGap) {
            if model.isMiniPlayerVisible {
                MiniPlayer(player: model.player)
                    .padding(.horizontal, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            PrettifyTabBar(
                selection: $model.selectedTab,
                onReselect: { tab in withAnimation { path(for: tab).wrappedValue = NavigationPath() } },
                onCreate: { model.createSheetPresented = true }
            )
        }
        .background(alignment: .bottom) {
            LinearGradient(
                stops: [
                    .init(color: surfaceColor.opacity(0), location: 0),
                    .init(color: surfaceColor.opacity(0.78), location: 0.3),
                    .init(color: surfaceColor.opacity(0.95), location: 0.55),
                    .init(color: surfaceColor, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: PrettifyChrome.height(miniPlayerVisible: model.isMiniPlayerVisible) + 40)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    private func path(for tab: AppTab) -> Binding<NavigationPath> {
        switch tab {
        case .home: return $homePath
        case .search: return $searchPath
        case .library: return $libraryPath
        }
    }

    private func closeSidebar() {
        sidebarDrag = 0
        model.sidebarPresented = false
    }

    private func sidebarCloseGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard model.sidebarPresented else { return }
                sidebarDrag = min(max(-value.translation.width, 0), width)
            }
            .onEnded { value in
                guard model.sidebarPresented else { return }
                if -value.translation.width > width * 0.3 || value.velocity.width < -500 {
                    closeSidebar()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { sidebarDrag = 0 }
                }
            }
    }

    /// Spotify opens sidebar pages on top of the tab you came from, tab bar included.
    private func openFromSidebar(_ route: SpotifyRoute) {
        closeSidebar()
        path(for: model.selectedTab).wrappedValue.append(route)
    }

    private func openPlaylistInLibrary(_ playlist: MusicPlaylist) {
        model.selectedTab = .library
        loadedTabs.insert(.library)
        libraryPath = NavigationPath()
        libraryPath.append(playlist)
    }

    #if DEBUG
    /// Opens a screen straight from a launch argument so deep screens can be
    /// captured without driving the UI.
    private func openPreviewFromLaunchArguments() {
        let arguments = Set(ProcessInfo.processInfo.arguments)
        func has(_ names: String...) -> Bool { names.contains(where: arguments.contains) }

        if has("-previewProfile") {
            homePath.append(SpotifyRoute.profile)
        } else if has("-previewSettings") {
            homePath.append(SpotifyRoute.settings)
        } else if has("-previewCustomization") {
            homePath.append(SpotifyRoute.settingsPage(.appearance))
        } else if has("-previewSidebar") {
            model.sidebarPresented = true
        } else if has("-previewCreate") {
            model.createSheetPresented = true
        } else if has("-showLibrary", "-previewPlaylist", "-previewPlaylistScrolled", "-previewLiked") {
            model.selectedTab = .library
            if has("-previewLiked") {
                libraryPath.append(SpotifyRoute.liked)
            } else if has("-previewPlaylist", "-previewPlaylistScrolled"),
                      let playlist = model.userState.playlists.first(where: { $0.name == "pills" }) ?? model.userState.playlists.first {
                libraryPath.append(playlist)
            }
        } else if has("-showSearch", "-previewAlbum", "-previewAlbumScrolled", "-previewAlbumWithArtwork",
                      "-previewArtist", "-previewArtistScrolled", "-previewArtistDiscography",
                      "-previewArtistSingles", "-previewArtistAbout", "-previewArtistDetails") {
            model.selectedTab = .search
            if has("-previewAlbum", "-previewAlbumScrolled", "-previewAlbumWithArtwork"),
               let album = model.catalog.albums.first(where: { $0.artworkTrackID != nil && ($0.releaseType ?? .album) == .album })
                ?? model.catalog.albums.first {
                searchPath.append(album)
            } else if has("-previewArtist", "-previewArtistScrolled", "-previewArtistDiscography",
                          "-previewArtistSingles", "-previewArtistAbout", "-previewArtistDetails"),
                      let artist = model.catalog.artists.max(by: { $0.albumIDs.count < $1.albumIDs.count }) {
                searchPath.append(artist)
            }
        } else if has("-previewPlayer", "-previewPlayerLyrics", "-previewQueue", "-previewEqualizer"),
                  let track = model.catalog.tracks.first(where: { $0.albumTitle == "TESTING" && $0.hasArtwork })
                      ?? model.catalog.tracks.first(where: { $0.hasArtwork })
                      ?? model.catalog.tracks.first {
            // The queue preview keeps whatever the restored snapshot holds so the
            // list has real entries to show.
            if !has("-previewQueue") || model.player.currentTrack == nil {
                model.player.configurePreview(track: track)
                if let album = model.album(id: track.albumID) {
                    model.player.setPlaybackSource(.album(album))
                }
            }
            model.playerPresented = true
        } else if has("-previewMiniPlayer") {
            // Starts a song the way a tap on a row does: the mini player has to
            // appear and the full player has to stay closed.
            if let track = model.catalog.tracks.first(where: { model.downloadedTrackIDs.contains($0.id) })
                ?? model.catalog.tracks.first {
                model.play(track, queue: Array(model.catalog.tracks.prefix(25)))
            }
        } else if has("-verifyLibraryMutations") {
            if let track = model.catalog.tracks.first {
                model.setLiked(track, liked: true)
            }
            model.createPlaylist(named: "New Playlist")
            model.selectedTab = .library
        }
    }
    #endif
}

/// Spotify's "Create" sheet.
struct SpotifyCreateSheet: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let onCreated: (MusicPlaylist) -> Void
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule()
                .fill(.white.opacity(0.3))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .padding(.bottom, 14)

            option(
                symbol: "music.note.list",
                title: "Playlist",
                subtitle: "Build a playlist with songs"
            ) { naming = true }

            option(
                symbol: "clock.arrow.circlepath",
                title: "Mix from recent plays",
                subtitle: "A playlist of what you've been listening to"
            ) { createRecentsMix() }
            .disabled(model.recentlyPlayedTrackIDs.isEmpty)
            .opacity(model.recentlyPlayedTrackIDs.isEmpty ? 0.4 : 1)

            option(
                symbol: "heart",
                title: "Playlist from Liked Songs",
                subtitle: "Start from the songs you love, then trim it"
            ) { createFromLiked() }
            .disabled(model.likedTracks.isEmpty)
            .opacity(model.likedTracks.isEmpty ? 0.4 : 1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .presentationDetents([.height(330)])
        .presentationCornerRadius(16)
        .presentationBackground(Color(red: 0.16, green: 0.16, blue: 0.16))
        .alert("Give your playlist a name", isPresented: $naming) {
            TextField("My playlist", text: $name)
            Button("Create") { finish(model.createPlaylist(named: name.isEmpty ? "My playlist" : name)) }
            Button("Cancel", role: .cancel) { name = "" }
        }
    }

    private func option(symbol: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 15) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .regular))
                    .frame(width: 54, height: 54)
                    .background(Color.white.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(PrettifyFont.text(16, weight: .bold))
                    Text(subtitle)
                        .font(PrettifyFont.text(13, weight: .medium))
                        .foregroundStyle(PrettifyTheme.subtle)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func createRecentsMix() {
        finish(model.createPlaylist(named: "Recently played mix", trackIDs: Array(model.recentlyPlayedTrackIDs.prefix(50))))
    }

    private func createFromLiked() {
        finish(model.createPlaylist(named: "Liked Songs mix", trackIDs: model.likedTracks.map(\.id)))
    }

    private func finish(_ playlist: MusicPlaylist?) {
        name = ""
        dismiss()
        guard let playlist else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onCreated(playlist)
    }
}
