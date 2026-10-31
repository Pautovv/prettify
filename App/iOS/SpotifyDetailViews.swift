import SwiftUI
import PhotosUI
import UIKit

struct SpotifyTrackRow: View {
    @EnvironmentObject private var model: PhoneAppModel
    let track: MusicTrack
    let queue: [MusicTrack]
    var showArtwork = false
    var showLikedIndicator = true
    var source: PlaybackSource? = nil
    var onPlay: (() -> Void)? = nil
    @State private var showingActions = false
    @AppStorage(AppearanceKeys.compactTrackRows) private var compactRows = false

    private var artworkSize: CGFloat { compactRows ? 42 : 52 }
    private var isCurrent: Bool { model.nowPlayingTrackID == track.id }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                onPlay?()
                model.play(track, queue: queue, source: source)
            } label: {
                HStack(spacing: 12) {
                    if showArtwork {
                        TrackArtworkView(track: track, cornerRadius: 4)
                            .frame(width: artworkSize, height: artworkSize)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(PrettifyFont.text(16, weight: .semibold))
                            .foregroundStyle(isCurrent ? PrettifyTheme.accent : .white)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if model.pendingPlaybackTrackID == track.id {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(PrettifyTheme.accent)
                            } else if model.downloadedTrackIDs.contains(track.id) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .foregroundStyle(PrettifyTheme.accent)
                            } else if model.downloadingTrackIDs.contains(track.id) {
                                ProgressView(value: model.downloadProgressByTrackID[track.id] ?? 0)
                                    .progressViewStyle(.circular)
                                    .controlSize(.mini)
                            }
                            Text(track.artistNames.joined(separator: ", "))
                                .lineLimit(1)
                        }
                        .font(PrettifyFont.text(13, weight: .semibold))
                        .foregroundStyle(PrettifyTheme.subtle)
                    }
                    Spacer(minLength: 4)
                    // Spotify only shows the bars while music is actually playing.
                    if isCurrent && model.isPlaying {
                        NowPlayingBars()
                            .transition(.opacity)
                            .accessibilityLabel("Now playing")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("trackRow")

            if showLikedIndicator && model.isLiked(track) {
                SpotifyAddedIcon(isAdded: true, size: 17)
            }

            Button { showingActions = true } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(.white.opacity(0.64))
                    .frame(width: 36, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More options for \(track.title)")
            .accessibilityIdentifier("trackMenu")
        }
        .frame(minHeight: showArtwork ? (compactRows ? 50 : 64) : (compactRows ? 46 : 56))
        .sheet(isPresented: $showingActions) {
            SpotifyTrackActionsSheet(track: track, playlistID: source?.playlistID)
        }
    }
}

struct SpotifyLikedSongsScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingRemoveDownload = false
    @State private var showingAddSongs = false
    @State private var searchQuery = ""
    @State private var selectedGenre: String?
    @State private var sortOrder: LikedSongsSort = .recent
    @State private var scrollAppearance = LikedSongsScrollAppearance()

    @State private var selection = LikedSongsSelection(tracks: [], visibleTracks: [], genres: [])
    @State private var selectionTask: Task<Void, Never>?
    @State private var isLoadingSelection = true
    private var tracks: [MusicTrack] { selection.tracks }
    private var visibleTracks: [MusicTrack] { selection.visibleTracks }
    private var genres: [String] { selection.genres }
    private let gradientColor = Color(red: 0.18, green: 0.37, blue: 0.89)
    private let surfaceColor = Color(red: 0.075, green: 0.075, blue: 0.075)

    var body: some View {
        List {
            likedHeader
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            Button { showingAddSongs = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus")
                        .font(.system(size: 25, weight: .light))
                        .frame(width: 52, height: 52)
                        .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
                    Text("Add songs")
                        .font(PrettifyFont.text(14, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            ForEach(visibleTracks) { track in
                SpotifyTrackRow(track: track, queue: visibleTracks, showArtwork: true, showLikedIndicator: false, source: .likedSongs)
                    .listRowInsets(EdgeInsets(top: 2, leading: 18, bottom: 2, trailing: 10))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 24, for: .scrollContent)
        .onScrollGeometryChange(for: Int.self) { geometry in
            let offset = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            return min(372, Int((offset / 4).rounded()) * 4)
        } action: { _, newOffset in
            scrollAppearance.offset = CGFloat(newOffset)
        }
        .background {
            LikedSongsBackdrop(appearance: scrollAppearance, gradientColor: gradientColor, surfaceColor: surfaceColor)
        }
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            LikedSongsCompactHeader(appearance: scrollAppearance, gradientColor: gradientColor,
                isPlaying: model.isPlaying(context: RecentContext.likedID),
                onBack: { dismiss() }, onPlay: playVisibleTracks)
        }
        .overlay {
            if tracks.isEmpty && !isLoadingSelection {
                ContentUnavailableView("Your liked songs will appear here", systemImage: "heart", description: Text("Tap the heart on any song to save it here."))
                    .padding(.top, 380)
                    .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $showingAddSongs) { SpotifyLikedAddSongsSheet() }
        .onAppear { rebuildSelection() }
        .onDisappear { selectionTask?.cancel() }
        .onChange(of: model.catalog.revision) { _, _ in rebuildSelection() }
        .onChange(of: model.userState.likedTrackIDs) { _, _ in rebuildSelection() }
        .onChange(of: model.userState.likedTrackChanges) { _, _ in rebuildSelection() }
        .onChange(of: searchQuery) { _, _ in rebuildSelection(debounce: true) }
        .onChange(of: selectedGenre) { _, _ in rebuildSelection() }
        .onChange(of: sortOrder) { _, _ in rebuildSelection() }
        .confirmationDialog("Remove Liked Songs downloads?", isPresented: $confirmingRemoveDownload) {
            Button("Remove downloads", role: .destructive) { model.setLikedSongsDownloaded(false) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var likedHeader: some View {
        let download = model.collectionDownloadProgress(for: tracks)
        return VStack(alignment: .leading, spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.14), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.17), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            .padding(.top, 8)

            HStack(spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                    TextField("", text: $searchQuery, prompt: Text("Find in Liked Songs").foregroundStyle(.white.opacity(0.85)))
                        .font(PrettifyFont.text(13, weight: .semibold))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))

                Menu {
                    ForEach(LikedSongsSort.allCases, id: \.self) { order in
                        Button {
                            sortOrder = order
                        } label: {
                            if sortOrder == order { Label(order.title, systemImage: "checkmark") }
                            else { Text(order.title) }
                        }
                    }
                } label: {
                    Text("Sort")
                        .font(PrettifyFont.text(12, weight: .bold))
                        .frame(width: 47, height: 38)
                        .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .foregroundStyle(.white)
            .padding(.top, 13)

            Text("Liked Songs")
                .font(PrettifyFont.text(23, weight: .bold))
                .padding(.top, 33)
            Text("\(tracks.count) songs")
                .font(PrettifyFont.text(12, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .padding(.top, 4)

            HStack(spacing: 21) {
                SpotifyLikedArtwork(iconSize: 18)
                    .frame(width: 28, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 3))

                Button {
                    switch download.buttonAction(isRequested: model.userState.likedSongsDownloaded) {
                    case .requestOrRetry: model.setLikedSongsDownloaded(true)
                    case .confirmRemoval: confirmingRemoveDownload = true
                    case .none: break
                    }
                } label: {
                    Group {
                        if model.userState.likedSongsDownloaded, !download.isComplete, download.totalCount > 0 {
                            ProgressView(value: download.fraction).progressViewStyle(.circular).tint(PrettifyTheme.accent)
                        } else {
                            Image(systemName: model.userState.likedSongsDownloaded && download.isComplete ? "arrow.down.circle.fill" : "arrow.down.circle")
                                .font(.system(size: 27, weight: .regular))
                                .foregroundStyle(model.userState.likedSongsDownloaded ? PrettifyTheme.accent : .white.opacity(0.7))
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .disabled(download.totalCount == 0)
                .accessibilityLabel(model.userState.likedSongsDownloaded ? "Downloaded" : "Download Liked Songs")
                .accessibilityValue(model.downloadStatus(for: tracks) ?? (download.isComplete ? "Downloaded" : "Not downloaded"))

                Spacer(minLength: 0)
                Button {
                    guard let first = visibleTracks.randomElement() else { return }
                    model.player.isShuffled = true
                    model.play(first, queue: visibleTracks, source: .likedSongs)
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(PrettifyTheme.accent)
                }
                .accessibilityLabel("Shuffle Liked Songs")
                SpotifyPlayButton(isPlaying: model.isPlaying(context: RecentContext.likedID), action: playVisibleTracks)
            }
            .buttonStyle(.plain)
            .padding(.top, 15)

            if model.userState.likedSongsDownloaded, let status = model.downloadStatus(for: tracks) {
                Text("\(status) · \(download.completedCount)/\(download.totalCount)")
                    .font(PrettifyFont.text(12, weight: .medium))
                    .foregroundStyle(PrettifyTheme.accent)
                    .padding(.top, 5)
            }

            if !genres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(genres, id: \.self) { genre in
                            Button { selectedGenre = selectedGenre == genre ? nil : genre } label: {
                                Text(genre)
                                    .font(PrettifyFont.text(11, weight: .bold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .background(selectedGenre == genre ? PrettifyTheme.accent : Color.white.opacity(0.13), in: Capsule())
                                    .foregroundStyle(selectedGenre == genre ? .black : .white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 16)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func playVisibleTracks() {
        model.playOrToggle(visibleTracks, source: .likedSongs)
    }

    private func rebuildSelection(debounce: Bool = false) {
        selectionTask?.cancel()
        let catalog = model.catalog
        let state = model.userState
        let query = searchQuery
        let genre = selectedGenre
        let sort = sortOrder
        selectionTask = Task { @MainActor in
            if debounce { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            let snapshot = await Task.detached(priority: .userInitiated) {
                LikedSongsSelection.make(catalog: catalog, state: state, query: query, genre: genre, sort: sort)
            }.value
            guard !Task.isCancelled else { return }
            selection = snapshot
            isLoadingSelection = false
        }
    }
}

// Scrolling only redraws the two decorative layers, never the collection of rows.
private final class LikedSongsScrollAppearance: ObservableObject {
    @Published var offset: CGFloat = 0
}

private struct LikedSongsBackdrop: View {
    @ObservedObject var appearance: LikedSongsScrollAppearance
    let gradientColor: Color
    let surfaceColor: Color

    var body: some View {
        LinearGradient(colors: [gradientColor, gradientColor.opacity(0.62), surfaceColor], startPoint: .top, endPoint: .bottom)
            .frame(height: 490)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .opacity(max(0, 1 - appearance.offset / 370))
            .background(surfaceColor)
            .ignoresSafeArea()
    }
}

private struct LikedSongsCompactHeader: View {
    @ObservedObject var appearance: LikedSongsScrollAppearance
    let gradientColor: Color
    var isPlaying = false
    let onBack: () -> Void
    let onPlay: () -> Void

    var body: some View {
        let opacity = Double(min(max((appearance.offset - 105) / 70, 0), 1))
        SpotifyCompactCollectionBar(title: "Liked Songs", gradientColor: gradientColor, onBack: onBack, onPlay: onPlay,
                                    isPlaying: isPlaying)
            .opacity(opacity)
            .allowsHitTesting(opacity > 0.9)
            .accessibilityHidden(opacity < 0.9)
    }
}

private extension LikedSongsSort {
    var title: String {
        switch self {
        case .recent: "Recently added"
        case .title: "Title"
        case .artist: "Artist"
        case .album: "Album"
        }
    }
}

private struct SpotifyLikedAddSongsSheet: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var availableTracks: [MusicTrack] {
        let needle = searchQuery.prettifyNormalized
        return model.catalog.tracks.filter {
            !model.isLiked($0) && (needle.isEmpty || [$0.title, $0.artistNames.joined(separator: " ")]
                .joined(separator: " ").prettifyNormalized.contains(needle))
        }
    }

    var body: some View {
        NavigationStack {
            List(availableTracks) { track in
                Button { model.setLiked(track, liked: true) } label: {
                    HStack(spacing: 12) {
                        TrackArtworkView(track: track, cornerRadius: 4).frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title).font(PrettifyFont.text(14, weight: .semibold))
                            Text(track.artistNames.joined(separator: ", "))
                                .font(PrettifyFont.text(12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "plus.circle").font(.system(size: 22))
                    }
                }
                .listRowBackground(Color.clear)
            }
            .searchable(text: $searchQuery, prompt: "Find songs")
            .navigationTitle("Add songs")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}

struct SpotifyPlaylistScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let playlistID: UUID
    @State private var selection: Set<String> = []
    @State private var editMode: EditMode = .inactive
    @State private var coverItem: PhotosPickerItem?
    @State private var addingSongs = false
    @State private var showingDetails = false
    @State private var showingTrackCards = false
    @State private var confirmingDelete = false
    @State private var searchQuery = ""
    @State private var confirmingRemoveDownload = false
    @State private var gradientColor = Color(red: 0.91, green: 0.18, blue: 0.28)
    @State private var scrollOffset: CGFloat = 0

    private let surfaceColor = Color(red: 0.075, green: 0.075, blue: 0.075)

    private var playlist: MusicPlaylist? { model.userState.playlists.first { $0.id == playlistID } }
    private var tracks: [MusicTrack] { playlist.map(model.tracks(in:)) ?? [] }
    private var visibleTracks: [MusicTrack] {
        let needle = searchQuery.prettifyNormalized
        guard !needle.isEmpty else { return tracks }
        return tracks.filter {
            [$0.title, $0.artistNames.joined(separator: " "), $0.albumTitle]
                .joined(separator: " ").prettifyNormalized.contains(needle)
        }
    }
    private var durationLabel: String {
        let seconds = Int(tracks.reduce(0) { $0 + max($1.duration, 0) })
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(max(minutes, 1))m"
    }
    private var compactHeaderOpacity: Double {
        Double(min(max((scrollOffset - 275) / 105, 0), 1))
    }
    private var pinnedActionsOpacity: Double {
        Double(min(max((scrollOffset - 495) / 55, 0), 1))
    }

    var body: some View {
        Group {
            if let playlist {
                ScrollViewReader { scrollProxy in
                List(selection: $selection) {
                    playlistHeader(playlist)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    playlistActions(playlist)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    ForEach(visibleTracks) { track in
                        SpotifyTrackRow(track: track, queue: visibleTracks, showArtwork: true, source: .playlist(playlist))
                            .tag(track.id)
                            .listRowInsets(EdgeInsets(top: 2, leading: 18, bottom: 2, trailing: 10))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    .onMove { source, destination in
                        if searchQuery.isEmpty {
                            model.moveTracks(in: playlistID, from: source, to: destination)
                        }
                    }

                    Color.clear.frame(height: 22)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onScrollGeometryChange(for: Int.self) { geometry in
                    let offset = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
                    return Int((offset / 4).rounded()) * 4
                } action: { _, newOffset in
                    scrollOffset = CGFloat(newOffset)
                }
                .background {
                    LinearGradient(
                        colors: [gradientColor, gradientColor.opacity(0.66), surfaceColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 650)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .opacity(max(0, 1 - scrollOffset / 520))
                    .background(surfaceColor)
                    .ignoresSafeArea()
                }
                .environment(\.editMode, $editMode)
                .toolbar(.hidden, for: .navigationBar)
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        compactPlaylistHeader(playlist)
                            .opacity(compactHeaderOpacity)
                            .allowsHitTesting(compactHeaderOpacity > 0.9)
                            .accessibilityHidden(compactHeaderOpacity < 0.9)

                        playlistActions(playlist)
                            .frame(height: 50)
                            .background(surfaceColor.opacity(0.97))
                            .opacity(pinnedActionsOpacity)
                            .allowsHitTesting(pinnedActionsOpacity > 0.9)
                            .accessibilityHidden(pinnedActionsOpacity < 0.9)
                    }
                }
                .sheet(isPresented: $showingDetails) {
                    SpotifyPlaylistDetailsSheet(playlistID: playlistID, coverItem: $coverItem)
                }
                .sheet(isPresented: $showingTrackCards) {
                    SpotifyPlaylistTrackCardsSheet(playlistID: playlistID)
                }
                .confirmationDialog("Remove this playlist's downloads?", isPresented: $confirmingRemoveDownload) {
                    Button("Remove downloads", role: .destructive) {
                        model.setPlaylistDownloaded(playlistID, downloaded: false)
                    }
                    Button("Cancel", role: .cancel) {}
                }
                .confirmationDialog("Delete this playlist?", isPresented: $confirmingDelete) {
                    Button("Delete playlist", role: .destructive) {
                        model.deletePlaylist(playlist)
                        dismiss()
                    }
                    Button("Cancel", role: .cancel) {}
                }
                .sheet(isPresented: $addingSongs) {
                    SpotifyPlaylistAddSongsSheet(playlistID: playlistID)
                }
                .onChange(of: coverItem) { _, item in
                    Task {
                        guard let data = try? await item?.loadTransferable(type: Data.self) else { return }
                        let cover = await Task.detached(priority: .userInitiated) {
                            UIImage(data: data)?.prettifySquareJPEG()
                        }.value
                        guard let cover else { return }
                        model.setPlaylistArtwork(cover, playlistID: playlist.id)
                        coverItem = nil
                    }
                }
                .task(id: playlist.updatedAt) {
                    if let hex = playlist.headerColorHex,
                       let color = Color(prettifyHexString: hex) {
                        gradientColor = color
                    } else if let data = playlist.artworkData {
                        let color = await Task.detached(priority: .utility) {
                            UIImage(data: data)?.prettifyAverageColor.prettifyPlaylistHeroColor
                        }.value
                        if let color { gradientColor = Color(uiColor: color) }
                    } else {
                        gradientColor = Color(red: 0.91, green: 0.18, blue: 0.28)
                    }
                }
                #if DEBUG
                .onAppear {
                    guard ProcessInfo.processInfo.arguments.contains("-previewPlaylistScrolled"),
                          let target = visibleTracks.dropFirst(4).first else { return }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        withAnimation(.easeInOut(duration: 1.25)) {
                            scrollProxy.scrollTo(target.id, anchor: .top)
                        }
                    }
                }
                #endif
                }
            } else {
                ContentUnavailableView("Playlist not found", systemImage: "music.note.list")
            }
        }
    }

    private func playlistActions(_ playlist: MusicPlaylist) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { addingSongs = true } label: {
                    SpotifyPlaylistPill(title: "Add", symbol: "plus")
                }
                Button {
                    guard searchQuery.isEmpty else { return }
                    if editMode != .active, (playlist.sortOrder ?? .custom) != .custom {
                        model.setPlaylistSort(.custom, playlistID: playlist.id)
                    }
                    withAnimation { editMode = editMode == .active ? .inactive : .active }
                    if editMode == .inactive { selection.removeAll() }
                } label: {
                    SpotifyPlaylistPill(title: editMode == .active ? "Done" : "Edit", symbol: "line.3.horizontal")
                }
                if editMode == .active, !selection.isEmpty {
                    Button(role: .destructive) {
                        model.removeTrackIDs(selection, from: playlistID)
                        selection.removeAll()
                    } label: {
                        SpotifyPlaylistPill(title: "Remove \(selection.count)", symbol: "trash")
                    }
                }
                Menu {
                    ForEach(MusicPlaylistSort.allCases, id: \.self) { sort in
                        Button {
                            model.setPlaylistSort(sort, playlistID: playlist.id)
                        } label: {
                            if (playlist.sortOrder ?? .custom) == sort {
                                Label(sort.displayName, systemImage: "checkmark")
                            } else {
                                Text(sort.displayName)
                            }
                        }
                    }
                } label: { SpotifyPlaylistPill(title: "Sort", symbol: "playlist.sort") }
                Button { showingDetails = true } label: {
                    SpotifyPlaylistPill(title: "Name & details", symbol: "pencil")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
    }

    private func compactPlaylistHeader(_ playlist: MusicPlaylist) -> some View {
        SpotifyCompactCollectionBar(
            title: playlist.name,
            gradientColor: gradientColor,
            onBack: { dismiss() },
            onPlay: { model.playOrToggle(tracks, source: .playlist(playlist)) },
            isPlaying: model.isPlaying(context: playlist.id.uuidString)
        )
    }

    private func playlistHeader(_ playlist: MusicPlaylist) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.14), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.17), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            .padding(.top, 8)

            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                TextField(
                    "",
                    text: $searchQuery,
                    prompt: Text("Find on this page").foregroundStyle(.white.opacity(0.9))
                )
                    .font(PrettifyFont.text(14, weight: .semibold))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                }
            }
            .foregroundStyle(.white.opacity(0.94))
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
            .padding(.top, 14)

            HStack {
                Spacer()
                SpotifyPlaylistArtwork(playlist: playlist)
                    .frame(width: 248, height: 248)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
                Spacer()
            }
            .padding(.top, 44)

            Text(playlist.name)
                .font(PrettifyFont.text(23, weight: .bold))
                .lineLimit(2)
                .padding(.top, 17)

            HStack(spacing: 7) {
                SpotifyProfileAvatar(profile: model.userState.profile, size: 22)
                Text(model.userState.profile.nickname)
                    .font(PrettifyFont.text(14, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.top, 8)

            HStack(spacing: 6) {
                Image(systemName: "globe")
                    .font(.system(size: 12))
                Text(durationLabel)
                    .font(PrettifyFont.text(13, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.68))
            .padding(.top, 10)

            if playlist.isDownloaded, let status = model.downloadStatus(for: tracks) {
                Text(status)
                    .font(PrettifyFont.text(12, weight: .medium))
                    .foregroundStyle(PrettifyTheme.accent)
                    .padding(.top, 4)
            }

            HStack(spacing: 21) {
                Button { showingTrackCards = true } label: {
                    SpotifyStackedTrackArtworks(tracks: tracks)
                }
                .disabled(tracks.isEmpty)
                .accessibilityLabel("View song cards")

                Button { handleDownload(playlist) } label: {
                    Group {
                        if let progress = playlist.isDownloaded ? model.downloadProgress(for: tracks) : nil {
                            ProgressView(value: progress)
                                .progressViewStyle(.circular)
                                .tint(PrettifyTheme.accent)
                        } else {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 27, weight: .regular))
                                .foregroundStyle(playlist.isDownloaded ? PrettifyTheme.accent : .white.opacity(0.7))
                        }
                    }
                    .frame(width: 28, height: 32)
                }
                .accessibilityLabel(playlist.isDownloaded ? "Downloaded" : "Download playlist")

                Menu {
                    Button { showingDetails = true } label: {
                        Label("Name & details", systemImage: "pencil")
                    }
                    PhotosPicker(selection: $coverItem, matching: .images) {
                        Label("Change cover", systemImage: "photo")
                    }
                    Button { showingDetails = true } label: {
                        Label("Customize gradient", systemImage: "paintpalette")
                    }
                    if playlist.artworkData != nil {
                        Button { model.setPlaylistArtwork(nil, playlistID: playlistID) } label: {
                            Label("Remove cover", systemImage: "photo.badge.minus")
                        }
                    }
                    Button { model.setPlaylistPinned(playlistID, pinned: !playlist.isPinned) } label: {
                        Label(playlist.isPinned ? "Unpin" : "Pin", systemImage: playlist.isPinned ? "pin.slash" : "pin")
                    }
                    Button { showingTrackCards = true } label: {
                        Label("Song cards", systemImage: "square.stack")
                    }
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Label("Delete playlist", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(.white.opacity(0.66))
                        .frame(width: 28, height: 36)
                }
                .accessibilityLabel("Playlist options")

                Spacer(minLength: 0)

                Button {
                    guard let first = tracks.randomElement() else { return }
                    model.player.isShuffled = true
                    model.play(first, queue: tracks, source: .playlist(playlist))
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(PrettifyTheme.accent)
                        .frame(width: 32, height: 40)
                }
                .accessibilityLabel("Shuffle playlist")

                SpotifyPlayButton(isPlaying: model.isPlaying(context: playlist.id.uuidString)) {
                    model.playOrToggle(tracks, source: .playlist(playlist))
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
            .padding(.bottom, 9)
        }
        .padding(.horizontal, 16)
    }

    private func handleDownload(_ playlist: MusicPlaylist) {
        if playlist.isDownloaded {
            if model.downloadProgress(for: tracks) == nil { confirmingRemoveDownload = true }
        } else {
            model.setPlaylistDownloaded(playlistID, downloaded: true)
        }
    }
}

struct SpotifyAlbumScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let album: MusicAlbum
    @State private var showingArtist = false
    @State private var gradientColor = Color(red: 0.52, green: 0.29, blue: 0.34)
    @State private var isCompactHeaderVisible = false
    @State private var confirmingRemoveDownload = false

    private let surfaceColor = Color(red: 0.075, green: 0.075, blue: 0.075)
    private var tracks: [MusicTrack] { model.tracks(in: album) }
    private var allDownloaded: Bool { !tracks.isEmpty && tracks.allSatisfy { model.downloadedTrackIDs.contains($0.id) } }
    private var isDownloading: Bool { tracks.contains { model.downloadingTrackIDs.contains($0.id) } }
    private var relatedAlbums: [MusicAlbum] {
        guard let artist = model.artist(id: album.artistID) else { return [] }
        return model.releases(for: artist)
            .filter { $0.id != album.id }
            .sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
        List {
            albumHeader
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            ForEach(tracks) { track in
                SpotifyTrackRow(track: track, queue: tracks)
                    .id(track.id)
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 10))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            releaseSummary
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            relatedReleases
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            releaseRights
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            let offset = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            return offset > 255
        } action: { _, isVisible in
            isCompactHeaderVisible = isVisible
        }
        .background {
            LinearGradient(
                colors: [gradientColor, gradientColor.opacity(0.66), surfaceColor],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 610)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .opacity(isCompactHeaderVisible ? 0 : 1)
            .background(surfaceColor)
            .ignoresSafeArea()
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showingArtist) {
            if let artist = model.artist(id: album.artistID) {
                SpotifyArtistScreen(artist: artist).prettifyChromeInset()
            }
        }
        .overlay(alignment: .top) {
            SpotifyCompactCollectionBar(
                title: album.title,
                gradientColor: gradientColor,
                onBack: { dismiss() },
                onPlay: { model.playOrToggle(tracks, source: .album(album)) },
                isPlaying: model.isPlaying(context: album.id),
                isCompact: isCompactHeaderVisible
            )
        }
        .task(id: album.artworkRevision) {
            if let image = await model.artworkImage(albumID: album.id, revision: album.artworkRevision) {
                let color = await Task.detached(priority: .utility) {
                    image.prettifyAverageColor.prettifyReleaseHeroColor
                }.value
                if !Task.isCancelled { gradientColor = Color(uiColor: color) }
            }
        }
        .confirmationDialog("Remove this release's downloads?", isPresented: $confirmingRemoveDownload) {
            Button("Remove downloads", role: .destructive) { model.setAlbumDownloaded(album, downloaded: false) }
            Button("Cancel", role: .cancel) {}
        }
        #if DEBUG
        .onAppear {
            guard ProcessInfo.processInfo.arguments.contains("-previewAlbumScrolled"),
                  let lastTrack = tracks.last else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeInOut(duration: 1.1)) {
                    scrollProxy.scrollTo(lastTrack.id, anchor: .top)
                }
            }
        }
        #endif
        }
    }

    private var albumHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                AlbumArtworkView(album: album, cornerRadius: 4)
                    .frame(width: 248, height: 248)
                    .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
                Spacer()
            }
            .padding(.top, 9)
            .frame(height: 273)

            Text(album.title)
                .font(PrettifyFont.text(23, weight: .bold))
                .lineLimit(2)
                .padding(.top, 7)

            if let artist = model.artist(id: album.artistID) {
                Button { showingArtist = true } label: {
                    HStack(spacing: 7) {
                        SpotifyArtistArtwork(artist: artist)
                            .frame(width: 22, height: 22)
                        Text(album.artistName)
                            .font(PrettifyFont.text(14, weight: .bold))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 7)
            } else {
                Text(album.artistName)
                    .font(PrettifyFont.text(14, weight: .bold))
                    .padding(.top, 7)
            }

            Text([album.releaseTypeName, album.year.map(String.init), album.genre].compactMap { $0 }.joined(separator: " • "))
                .font(PrettifyFont.text(12, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .padding(.top, 7)

            HStack(spacing: 20) {
                AlbumArtworkView(album: album, cornerRadius: 3)
                    .frame(width: 28, height: 36)

                Button { model.toggleSavedAlbum(album) } label: {
                    SpotifyAddedIcon(isAdded: model.isAlbumSaved(album), size: 27, idleColor: .white.opacity(0.78))
                        .frame(width: 30, height: 36)
                }
                .accessibilityLabel(model.isAlbumSaved(album) ? "Remove from Your Library" : "Add to Your Library")

                Button {
                    if allDownloaded {
                        confirmingRemoveDownload = true
                    } else if !isDownloading {
                        model.setAlbumDownloaded(album, downloaded: true)
                    }
                } label: {
                    Group {
                        if isDownloading, let progress = model.downloadProgress(for: tracks) {
                            ProgressView(value: progress)
                                .progressViewStyle(.circular)
                                .tint(PrettifyTheme.accent)
                        } else {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 26, weight: .regular))
                                .foregroundStyle(allDownloaded ? PrettifyTheme.accent : .white.opacity(0.7))
                        }
                    }
                    .frame(width: 29, height: 34)
                }
                .accessibilityLabel(allDownloaded ? "Downloaded" : "Download release")

                Menu {
                    Button { model.toggleSavedAlbum(album) } label: {
                        Label(model.isAlbumSaved(album) ? "Remove from Your Library" : "Add to Your Library",
                              systemImage: model.isAlbumSaved(album) ? "checkmark.circle.fill" : "plus.circle")
                    }
                    if let first = tracks.first {
                        Button { model.playNext(first) } label: {
                            Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                    }
                    Button {
                        for track in tracks { model.addToQueue(track) }
                    } label: {
                        Label("Add to queue", systemImage: "text.badge.plus")
                    }
                    if let artist = model.artist(id: album.artistID) {
                        NavigationLink(value: artist) {
                            Label("Go to artist", systemImage: "person")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(.white.opacity(0.66))
                        .frame(width: 30, height: 36)
                }
                .accessibilityLabel("Release options")

                Spacer(minLength: 0)

                Button {
                    guard let first = tracks.randomElement() else { return }
                    model.player.isShuffled = true
                    model.play(first, queue: tracks)
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(PrettifyTheme.accent)
                        .frame(width: 32, height: 40)
                }
                .accessibilityLabel("Shuffle release")

                SpotifyPlayButton(isPlaying: model.isPlaying(context: album.id)) {
                    model.playOrToggle(tracks, source: .album(album))
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 13)
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 16)
    }

    private var releaseSummary: some View {
        Text("\(tracks.count) \(tracks.count == 1 ? "song" : "songs") • \(SpotifyReleaseDuration.full(tracks))")
            .font(PrettifyFont.text(12, weight: .bold))
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 28)
    }

    private var relatedReleases: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("More by \(model.artist(id: album.artistID)?.name ?? album.artistName)")
                    .font(PrettifyFont.text(20, weight: .bold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if model.artist(id: album.artistID) != nil {
                    Button { showingArtist = true } label: {
                        Text("Show all")
                            .font(PrettifyFont.text(12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)

            if relatedAlbums.isEmpty {
                Text("No other releases in your library yet")
                    .font(PrettifyFont.text(13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.56))
                    .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(relatedAlbums.prefix(12)) { related in
                            NavigationLink(value: related) {
                                VStack(alignment: .leading, spacing: 7) {
                                    AlbumArtworkView(album: related, cornerRadius: 4)
                                        .frame(width: 148, height: 148)
                                    Text(related.title)
                                        .font(PrettifyFont.text(14, weight: .bold))
                                        .lineLimit(1)
                                    Text([related.year.map(String.init), related.releaseTypeName].compactMap { $0 }.joined(separator: " • "))
                                        .font(PrettifyFont.text(12, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.66))
                                        .lineLimit(1)
                                }
                                .frame(width: 148, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .padding(.top, 7)
        .padding(.bottom, 25)
    }

    private var releaseRights: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let year = album.year {
                Text(String(year))
                    .font(PrettifyFont.text(13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.73))
            }
            if let notice = album.recordingNotice?.prettifyNilIfEmpty {
                Text(notice)
            }
            if let notice = album.copyrightNotice?.prettifyNilIfEmpty {
                Text(notice)
            }
            if album.recordingNotice?.prettifyNilIfEmpty == nil,
               album.copyrightNotice?.prettifyNilIfEmpty == nil {
                Text("Rights information is not in the local file metadata")
            }
        }
        .font(PrettifyFont.text(11, weight: .medium))
        .foregroundStyle(.white.opacity(0.56))
        .padding(.horizontal, 16)
        .padding(.top, 7)
        .padding(.bottom, 32)
    }
}

private enum SpotifyReleaseDuration {
    static func full(_ tracks: [MusicTrack]) -> String {
        let seconds = Int(tracks.reduce(0) { $0 + max($1.duration, 0) })
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        if hours > 0 { return "\(hours)hr \(minutes)min" }
        return "\(max(minutes, 1))min"
    }
}

struct SpotifyArtistScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let artist: MusicArtist
    @State private var isCompactHeaderVisible = false
    @State private var showingDiscography = false
    @State private var showingAbout = false
    @State private var showingPopularTracks = false

    private let surface = Color(red: 0.075, green: 0.075, blue: 0.075)
    private var currentArtist: MusicArtist { model.artist(id: artist.id) ?? artist }
    private var releases: [MusicAlbum] { model.releases(for: currentArtist) }
    private var tracks: [MusicTrack] { model.tracks(for: currentArtist) }
    private var featuredAlbums: [MusicAlbum] {
        let albums = releases.filter { ($0.releaseType ?? .album) == .album }
        return Array((albums.isEmpty ? releases : albums).prefix(4))
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    hero
                    VStack(alignment: .leading, spacing: 0) {
                        artistSummary
                        controls
                        musicTab
                        popularSection
                        popularReleasesSection.id("artist-releases")
                        aboutSection.id("artist-about")
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 36)
                }
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                let offset = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
                return offset > 305
            } action: { _, isVisible in
                isCompactHeaderVisible = isVisible
            }
            .background(surface)
            .ignoresSafeArea(edges: .top)
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .top) {
                SpotifyArtistNavigationBar(title: currentArtist.name, onBack: { dismiss() })
                    .opacity(isCompactHeaderVisible ? 1 : 0)
                    .allowsHitTesting(isCompactHeaderVisible)
            }
            .navigationDestination(isPresented: $showingDiscography) {
                SpotifyArtistDiscographyScreen(artist: currentArtist).prettifyChromeInset()
            }
            .navigationDestination(isPresented: $showingAbout) {
                SpotifyArtistAboutScreen(artist: currentArtist).prettifyChromeInset()
            }
            .navigationDestination(isPresented: $showingPopularTracks) {
                SpotifyArtistTracksScreen(artist: currentArtist).prettifyChromeInset()
            }
            #if DEBUG
            .onAppear {
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("-previewArtistDiscography") || arguments.contains("-previewArtistSingles") {
                    showingDiscography = true
                } else if arguments.contains("-previewArtistAbout") || arguments.contains("-previewArtistDetails") {
                    showingAbout = true
                } else if arguments.contains("-previewArtistScrolled") {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        withAnimation(.easeInOut(duration: 0.8)) {
                            scrollProxy.scrollTo("artist-releases", anchor: .top)
                        }
                    }
                }
            }
            #endif
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            SpotifyArtistHeroArtwork(artist: currentArtist)
                .frame(maxWidth: .infinity)
                .frame(height: 360)
                .clipped()
                .contentShape(Rectangle())
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.28), location: 0),
                    .init(color: .clear, location: 0.22),
                    .init(color: .black.opacity(0.52), location: 0.58),
                    .init(color: surface.opacity(0.97), location: 0.9),
                    .init(color: surface, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 6) {
                Text(currentArtist.name)
                    .font(PrettifyFont.text(42, weight: .bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .shadow(color: .black.opacity(0.55), radius: 10, y: 3)
                if currentArtist.isVerifiedByPrettify ?? true {
                    HStack(spacing: 6) {
                        SpotifyVerifiedBadge(size: 20)
                        Text("Verified Artist")
                            .font(PrettifyFont.text(14, weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 13)
        }
        .frame(height: 360)
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.4), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            .padding(.leading, 16)
            .padding(.top, 58)
        }
    }

    private var artistSummary: some View {
        Group {
            if let listeners = currentArtist.monthlyListeners {
                Text("\(listeners.formatted()) monthly listeners")
            } else {
                Text("\(tracks.count) songs • \(releases.count) releases")
            }
        }
        .font(PrettifyFont.text(12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.7))
        .padding(.top, 8)
    }

    private var controls: some View {
        HStack(spacing: 17) {
            if let album = releases.first {
                AlbumArtworkView(album: album, cornerRadius: 3)
                    .frame(width: 29, height: 37)
            }
            Button { model.toggleFollow(currentArtist) } label: {
                Text(model.isFollowing(currentArtist) ? "Following" : "Follow")
                    .font(PrettifyFont.text(12, weight: .bold))
                    .padding(.horizontal, 16)
                    .frame(height: 31)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.58), lineWidth: 1))
            }
            .accessibilityLabel(model.isFollowing(currentArtist) ? "Unfollow artist" : "Follow artist")
            Menu {
                Button { showingDiscography = true } label: {
                    Label("See discography", systemImage: "square.stack")
                }
                Button { showingAbout = true } label: {
                    Label("About", systemImage: "info.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: 30, height: 36)
            }
            .accessibilityLabel("Artist options")
            Spacer(minLength: 0)
            Button {
                guard let first = tracks.randomElement() else { return }
                model.player.isShuffled = true
                model.play(first, queue: tracks, source: .artist(currentArtist))
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(PrettifyTheme.accent)
                    .frame(width: 32, height: 40)
            }
            .accessibilityLabel("Shuffle artist")
            SpotifyPlayButton(isPlaying: model.isPlaying(context: currentArtist.id)) {
                model.playOrToggle(tracks, source: .artist(currentArtist))
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 13)
    }

    private var musicTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Music")
                .font(PrettifyFont.text(14, weight: .bold))
            Capsule()
                .fill(PrettifyTheme.accent)
                .frame(width: 47, height: 2)
        }
        .padding(.top, 15)
    }

    private var popularSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Popular")
                .font(PrettifyFont.text(20, weight: .bold))
                .padding(.bottom, 4)
            ForEach(Array(tracks.prefix(5).enumerated()), id: \.element.id) { index, track in
                HStack(spacing: 8) {
                    Text("\(index + 1)")
                        .font(PrettifyFont.text(12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                        .frame(width: 15)
                    SpotifyTrackRow(track: track, queue: tracks, showArtwork: true, showLikedIndicator: false)
                }
            }
            if tracks.count > 5 {
                Button("See more") { showingPopularTracks = true }
                .font(PrettifyFont.text(12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.top, 7)
            }
        }
        .padding(.top, 25)
    }

    private var popularReleasesSection: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Popular Releases")
                    .font(PrettifyFont.text(20, weight: .bold))
                Spacer(minLength: 8)
                Button("Show all") { showingDiscography = true }
                    .font(PrettifyFont.text(12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
            }
            ForEach(featuredAlbums) { album in
                NavigationLink(value: album) {
                    SpotifyArtistReleaseRow(album: album)
                }
                .buttonStyle(.plain)
            }
            if !releases.isEmpty {
                Button { showingDiscography = true } label: {
                    Text("See discography")
                        .font(PrettifyFont.text(12, weight: .semibold))
                        .padding(.horizontal, 17)
                        .frame(height: 31)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
            }
        }
        .padding(.top, 34)
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("About")
                .font(PrettifyFont.text(20, weight: .bold))
            Button { showingAbout = true } label: {
                VStack(alignment: .leading, spacing: 0) {
                    SpotifyArtistAboutArtwork(artist: currentArtist)
                        .frame(maxWidth: .infinity)
                        .frame(height: 245)
                        .clipped()
                        .contentShape(Rectangle())
                    VStack(alignment: .leading, spacing: 8) {
                        if let rank = currentArtist.worldRank {
                            Text("#\(rank.formatted()) in Top Artists")
                                .font(PrettifyFont.text(12, weight: .semibold))
                        }
                        HStack(spacing: 5) {
                            Text(currentArtist.name)
                                .font(PrettifyFont.text(18, weight: .bold))
                            if currentArtist.isVerifiedByPrettify ?? true {
                                SpotifyVerifiedBadge(size: 18)
                            }
                            Spacer()
                            Text(model.isFollowing(currentArtist) ? "Following" : "Follow")
                                .font(PrettifyFont.text(11, weight: .semibold))
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 1))
                        }
                        if let listeners = currentArtist.monthlyListeners {
                            Text("\(listeners.formatted()) monthly listeners")
                                .font(PrettifyFont.text(12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        if let biography = currentArtist.biography?.prettifyNilIfEmpty {
                            Text(biography)
                                .font(PrettifyFont.text(12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(3)
                        }
                    }
                    .padding(15)
                }
                .background(Color(red: 0.16, green: 0.16, blue: 0.16), in: RoundedRectangle(cornerRadius: 9))
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 34)
    }
}

private struct SpotifyArtistNavigationBar: View {
    let title: String
    let onBack: () -> Void

    var body: some View {
        HStack {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.13), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 1))
            }
            Spacer()
            Text(title)
                .font(PrettifyFont.text(16, weight: .bold))
                .lineLimit(1)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background {
            Color(red: 0.075, green: 0.075, blue: 0.075)
                .frame(height: 160)
                .offset(y: -52)
        }
    }
}

/// A real artist photo when Owner Studio has one. Otherwise the artist's own
/// covers stand in: a mosaic for a deep discography, a single full-bleed sleeve
/// for a short one.
private struct SpotifyArtistHeroArtwork: View {
    @EnvironmentObject private var model: PhoneAppModel
    let artist: MusicArtist
    @State private var image: UIImage?

    private var covers: [MusicAlbum] {
        Array(model.releases(for: artist).filter { $0.artworkTrackID != nil }.prefix(4))
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if covers.count >= 4 {
                mosaic
            } else if let album = covers.first ?? model.releases(for: artist).first {
                AlbumArtworkView(album: album, cornerRadius: 0, maxPixelSize: 1_100)
                    .blur(radius: 2)
                    .saturation(1.05)
            } else {
                LinearGradient(
                    colors: [Color(red: 0.27, green: 0.27, blue: 0.3), .black],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .overlay {
                    Image(systemName: "music.mic")
                        .font(.system(size: 76, weight: .light))
                        .foregroundStyle(.white.opacity(0.22))
                }
            }
        }
        .overlay(Color.black.opacity(image == nil ? 0.32 : 0))
        .task(id: "\(artist.id)-\(artist.artworkRevision ?? 0)") {
            image = await model.artistArtworkImage(artist: artist)
        }
    }

    private var mosaic: some View {
        GeometryReader { proxy in
            let halfWidth = proxy.size.width / 2
            let halfHeight = proxy.size.height / 2
            ForEach(Array(covers.enumerated()), id: \.element.id) { index, album in
                AlbumArtworkView(album: album, cornerRadius: 0, maxPixelSize: 700)
                    .frame(width: halfWidth, height: halfHeight)
                    .position(
                        x: index.isMultiple(of: 2) ? halfWidth / 2 : halfWidth * 1.5,
                        y: index < 2 ? halfHeight / 2 : halfHeight * 1.5
                    )
            }
        }
    }
}

private struct SpotifyArtistAboutArtwork: View {
    @EnvironmentObject private var model: PhoneAppModel
    let artist: MusicArtist
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                SpotifyArtistHeroArtwork(artist: artist)
            }
        }
        .task(id: "\(artist.id)-\(artist.aboutArtworkRevision ?? 0)") {
            image = await model.artistAboutArtworkImage(artist: artist)
        }
    }
}

private struct SpotifyArtistReleaseRow: View {
    let album: MusicAlbum

    var body: some View {
        HStack(spacing: 12) {
            AlbumArtworkView(album: album, cornerRadius: 4)
                .frame(width: 68, height: 68)
            VStack(alignment: .leading, spacing: 5) {
                Text(album.title)
                    .font(PrettifyFont.text(14, weight: .semibold))
                    .lineLimit(2)
                Text("\(album.releaseTypeName) • \(album.year.map(String.init) ?? "—")")
                    .font(PrettifyFont.text(12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.66))
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 74)
        .contentShape(Rectangle())
    }
}

private enum SpotifyArtistReleaseFilter: String, CaseIterable {
    case albums = "Albums"
    case singles = "Singles & EPs"
}

private struct SpotifyArtistTracksScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    let artist: MusicArtist

    var body: some View {
        let tracks = model.tracks(for: artist)
        SpotifyPage(title: artist.name) {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text("Popular")
                    .prettifyTitle(23)
                    .padding(.bottom, 8)
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    HStack(spacing: 8) {
                        Text("\(index + 1)")
                            .font(PrettifyFont.text(13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 24)
                        SpotifyTrackRow(track: track, queue: tracks, showArtwork: true, showLikedIndicator: false,
                                        source: .artist(artist))
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(16)
        }
    }
}

private struct SpotifyArtistDiscographyScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let artist: MusicArtist
    @State private var filter: SpotifyArtistReleaseFilter = .albums

    private var releases: [MusicAlbum] {
        model.releases(for: artist)
            .filter { album in
                let type = album.releaseType ?? .album
                return filter == .albums ? type == .album : type == .single || type == .ep
            }
            .sorted {
                if $0.year != $1.year { return ($0.year ?? 0) > ($1.year ?? 0) }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 13) {
                SpotifyArtistNavigationBar(title: "Releases", onBack: { dismiss() })
                    .padding(.horizontal, -16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SpotifyArtistReleaseFilter.allCases, id: \.self) { option in
                            Button { filter = option } label: {
                                Text(option.rawValue)
                                    .font(PrettifyFont.text(11, weight: .bold))
                                    .padding(.horizontal, 14)
                                    .frame(height: 30)
                                    .background(filter == option ? Color.white.opacity(0.24) : Color.white.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text(filter.rawValue)
                    .font(PrettifyFont.text(17, weight: .bold))
                    .padding(.top, 3)
                if releases.isEmpty {
                    Text("No \(filter.rawValue.lowercased()) in your library yet")
                        .font(PrettifyFont.text(13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.top, 20)
                } else {
                    ForEach(releases) { album in
                        NavigationLink(value: album) {
                            SpotifyArtistReleaseRow(album: album)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(Color(red: 0.075, green: 0.075, blue: 0.075))
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-previewArtistSingles") { filter = .singles }
            #endif
        }
    }
}

private struct SpotifyArtistAboutScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let artist: MusicArtist
    @State private var scrollOffset: CGFloat = 0

    private var displayArtist: MusicArtist {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-previewArtistDetails") {
            var preview = artist
            var details = ArtistProfileDetails()
            details.authenticity = "This artist has an active fanbase and a verified profile on prettify."
            details.releases = "Releasing music since 2011, with albums, EPs and singles."
            details.editorialPlaylists = "Featured in prettify playlists and fan collections."
            details.concerts = "Recent concerts and venues can be listed here."
            details.claimedProfile = "This artist has a claimed profile in prettify for Artists."
            preview.artistDetails = details
            preview.biography = nil
            preview.monthlyListeners = nil
            preview.worldRank = nil
            return preview
        }
        #endif
        return artist
    }
    private var details: ArtistProfileDetails { displayArtist.displayArtistDetails }
    private var aboutPhotoHeight: CGFloat {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-previewArtistDetails") { return 260 }
        #endif
        return 355
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SpotifyArtistAboutArtwork(artist: displayArtist)
                    .frame(maxWidth: .infinity)
                    .frame(height: aboutPhotoHeight)
                    .clipped()
                    .contentShape(Rectangle())
                    .padding(.bottom, 22)
                if let rank = displayArtist.worldRank {
                    Text("#\(rank.formatted())")
                        .font(PrettifyFont.text(35, weight: .bold))
                    Text("in the world")
                        .font(PrettifyFont.text(12, weight: .semibold))
                        .padding(.bottom, 27)
                }
                if let listeners = displayArtist.monthlyListeners {
                    Text(listeners.formatted())
                        .font(PrettifyFont.text(35, weight: .bold))
                    Text("monthly listeners")
                        .font(PrettifyFont.text(12, weight: .semibold))
                        .padding(.bottom, 27)
                }
                if let biography = displayArtist.biography?.prettifyNilIfEmpty {
                    Text(biography)
                        .font(PrettifyFont.text(15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !details.visibleKinds.isEmpty {
                    VStack(alignment: .leading, spacing: 17) {
                        HStack(spacing: 8) {
                            Text("Artist details")
                                .font(PrettifyFont.text(18, weight: .bold))
                            Text("Beta")
                                .font(PrettifyFont.text(9, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .frame(height: 16)
                                .background(PrettifyTheme.accent, in: RoundedRectangle(cornerRadius: 3))
                        }
                        ForEach(details.visibleKinds) { kind in
                            HStack(alignment: .top, spacing: 12) {
                                ArtistDetailSymbol(kind: kind, size: 16)
                                    .frame(width: 20)
                                    .padding(.top, 2)
                                Text(details.text(for: kind)?.prettifyNilIfEmpty ?? "")
                                    .font(PrettifyFont.text(12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.72))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(17)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.top, 30)
                }

                socialLinks
                    .padding(.top, 26)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 36)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Int.self) { geometry in
            let offset = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            return Int((offset / 4).rounded()) * 4
        } action: { _, offset in
            scrollOffset = CGFloat(offset)
        }
        .background(Color(red: 0.075, green: 0.075, blue: 0.075))
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            SpotifyArtistNavigationBar(title: artist.name, onBack: { dismiss() })
                .background(Color.black.opacity(min(max(scrollOffset / 220, 0), 0.5)))
        }
    }

    private var socialLinks: some View {
        VStack(alignment: .leading, spacing: 23) {
            if let url = safeURL(artist.facebookURL) {
                Link(destination: url) { Label("Facebook", systemImage: "f.circle.fill") }
            }
            if let url = safeURL(artist.instagramURL) {
                Link(destination: url) { Label("Instagram", systemImage: "camera") }
            }
            if let url = safeURL(artist.xURL) {
                Link(destination: url) { Label("X", systemImage: "xmark") }
            }
        }
        .font(PrettifyFont.text(14, weight: .semibold))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func safeURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host != nil else { return nil }
        return url
    }
}

enum SpotifyProfileGradient {
    static let options = ["Graphite", "Forest", "Bordeaux", "Ocean", "Violet"]

    static func colors(for option: String) -> [Color] {
        let top: Color
        switch option {
        case "Forest": top = Color(red: 0.20, green: 0.35, blue: 0.29)
        case "Bordeaux": top = Color(red: 0.43, green: 0.19, blue: 0.24)
        case "Ocean": top = Color(red: 0.18, green: 0.32, blue: 0.43)
        case "Violet": top = Color(red: 0.31, green: 0.24, blue: 0.42)
        default: top = Color(red: 0.40, green: 0.43, blue: 0.40)
        }
        return [top, top.opacity(0.64), Color(red: 0.075, green: 0.075, blue: 0.075)]
    }
}

struct SpotifyProfileScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("prettify.profileGradient") private var profileGradient = "Graphite"
    @State private var editingProfile = false
    @State private var managingPlaylists = false
    @State private var creatingPlaylist = false
    @State private var playlistName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                LinearGradient(colors: SpotifyProfileGradient.colors(for: profileGradient), startPoint: .top, endPoint: .bottom)
                    .overlay {
                        RadialGradient(colors: [.white.opacity(0.11), .clear], center: .topLeading, startRadius: 0, endRadius: 330)
                    }
                    .frame(height: 250)
                    .overlay(alignment: .bottomLeading) {
                        HStack(alignment: .center, spacing: 16) {
                            SpotifyProfileAvatar(profile: model.userState.profile, size: 126)
                                .shadow(color: .black.opacity(0.42), radius: 22, y: 10)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(model.userState.profile.nickname)
                                    .font(PrettifyFont.text(31, weight: .bold))
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.76)
                                Text("0 followers · \(model.userState.followedArtistIDs?.count ?? 0) following")
                                    .font(PrettifyFont.text(13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.78))
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                    }
                    .padding(.horizontal, -18)

                HStack(spacing: 22) {
                    Button("Edit") { editingProfile = true }
                        .font(PrettifyFont.text(14, weight: .bold))
                        .padding(.horizontal, 21)
                        .frame(height: 40)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 1.2))
                    ShareLink(item: "My library in prettify") { Image(systemName: "square.and.arrow.up") }
                    NavigationLink { SpotifySettingsScreen() } label: { Image(systemName: "gearshape") }
                    Menu {
                        Button("Create playlist", systemImage: "plus") { creatingPlaylist = true }
                        Button("Manage playlists", systemImage: "pencil") { managingPlaylists = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    Spacer()
                }
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.white.opacity(0.82))
                .buttonStyle(.plain)

                HStack {
                    Text("Playlists")
                        .font(PrettifyFont.text(24, weight: .bold))
                    Spacer()
                    Menu {
                        Button("Create playlist", systemImage: "plus") { creatingPlaylist = true }
                        Button("Manage playlists", systemImage: "pencil") { managingPlaylists = true }
                    } label: {
                        Label("Manage", systemImage: "pencil")
                            .font(PrettifyFont.text(14, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                }

                LazyVStack(spacing: 14) {
                    ForEach(model.userState.playlists) { playlist in
                        NavigationLink(value: playlist) {
                            HStack(spacing: 14) {
                                SpotifyPlaylistArtwork(playlist: playlist).frame(width: 58, height: 58)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(playlist.name).font(PrettifyFont.text(17, weight: .bold)).lineLimit(1)
                                    Text("\(playlist.trackIDs.count) songs • \(model.userState.profile.nickname)")
                                        .font(PrettifyFont.text(13, weight: .medium))
                                        .foregroundStyle(PrettifyTheme.subtle)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 17, weight: .regular))
                                    .foregroundStyle(PrettifyTheme.subtle)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 120)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(red: 0.075, green: 0.075, blue: 0.075))
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 47, height: 47)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.17)))
            }
            .accessibilityLabel("Back")
            .padding(.leading, 16)
            .padding(.top, 8)
        }
        .sheet(isPresented: $editingProfile) { SpotifyProfileEditor() }
        .sheet(isPresented: $managingPlaylists) { SpotifyProfilePlaylistManager() }
        .alert("New playlist", isPresented: $creatingPlaylist) {
            TextField("Playlist name", text: $playlistName)
            Button("Create") {
                model.createPlaylist(named: playlistName)
                playlistName = ""
            }
            Button("Cancel", role: .cancel) { playlistName = "" }
        }
    }
}

private struct SpotifyProfilePlaylistManager: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDeletion: MusicPlaylist?
    @State private var confirmingDeletion = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.userState.playlists) { playlist in
                    HStack(spacing: 12) {
                        SpotifyPlaylistArtwork(playlist: playlist)
                            .frame(width: 48, height: 48)
                        Text(playlist.name)
                            .font(PrettifyFont.text(15, weight: .semibold))
                        Spacer()
                        Button {
                            pendingDeletion = playlist
                            confirmingDeletion = true
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.red)
                                .frame(width: 38, height: 44)
                        }
                        .accessibilityLabel("Delete \(playlist.name)")
                    }
                }
            }
            .navigationTitle("Manage playlists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Delete \(pendingDeletion?.name ?? "playlist")?",
                isPresented: $confirmingDeletion
            ) {
                Button("Delete playlist", role: .destructive) {
                    if let pendingDeletion { model.deletePlaylist(pendingDeletion) }
                    pendingDeletion = nil
                }
                Button("Cancel", role: .cancel) { pendingDeletion = nil }
            } message: {
                Text("This removes the playlist from your library.")
            }
        }
        .environmentObject(model)
    }
}

struct SpotifyProfileEditor: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    @State private var nickname = ""
    @State private var bio = ""
    @State private var avatarData: Data?
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            SpotifyProfileAvatar(profile: LocalProfile(nickname: nickname.isEmpty ? "P" : nickname, bio: bio, avatarData: avatarData), size: 132)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "camera.fill").foregroundStyle(.black).padding(10).background(PrettifyTheme.accent, in: Circle())
                                }
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section("Profile") {
                    TextField("Name", text: $nickname)
                    TextField("Bio", text: $bio, axis: .vertical).lineLimit(3...6)
                }
            }
            .scrollContentBackground(.hidden)
            .background(PrettifyTheme.background)
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.updateProfile(nickname: nickname, bio: bio, avatarData: avatarData)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                nickname = model.userState.profile.nickname
                bio = model.userState.profile.bio
                avatarData = model.userState.profile.avatarData
            }
            .onChange(of: photoItem) { _, item in
                Task {
                    guard let data = try? await item?.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                    avatarData = image.prettifySquareJPEG()
                }
            }

        }
        .preferredColorScheme(.dark)
    }
}

private struct SpotifyPlaylistPill: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            icon
                .frame(width: 20, height: 22)
            Text(title)
                .font(PrettifyFont.text(13, weight: .bold))
                .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Color(red: 0.16, green: 0.16, blue: 0.16), in: Capsule())
    }

    @ViewBuilder private var icon: some View {
        if symbol == "playlist.sort" {
            VStack(spacing: 1) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .semibold))
                Rectangle().frame(width: 17, height: 1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
        } else {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
        }
    }
}

private struct SpotifyPlaylistAddSongsSheet: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let playlistID: UUID
    @State private var query = ""
    @State private var results: [MusicTrack] = []

    private var existingIDs: Set<String> {
        Set(model.userState.playlists.first { $0.id == playlistID }?.trackIDs ?? [])
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(results) { track in
                    Button {
                        model.add(track, to: playlistID)
                    } label: {
                        HStack(spacing: 12) {
                            TrackArtworkView(track: track, cornerRadius: 3)
                                .frame(width: 46, height: 46)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title).lineLimit(1)
                                Text(track.artistNames.joined(separator: ", "))
                                    .font(PrettifyFont.text(13))
                                    .foregroundStyle(PrettifyTheme.subtle)
                                    .lineLimit(1)
                            }
                            Spacer()
                            SpotifyAddedIcon(isAdded: existingIDs.contains(track.id), size: 22, idleColor: PrettifyTheme.subtle)
                        }
                    }
                    .disabled(existingIDs.contains(track.id))
                    .listRowBackground(PrettifyTheme.background)
                }
            }
            .scrollContentBackground(.hidden)
            .background(PrettifyTheme.background)
            .searchable(text: $query, prompt: "Search songs")
            .navigationTitle("Add songs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let catalogTracks = model.catalog.tracks
            let search = query
            let found = await Task.detached(priority: .userInitiated) {
                let needle = search.prettifyNormalized
                guard !needle.isEmpty else { return Array(catalogTracks.prefix(80)) }
                return Array(catalogTracks.lazy.filter {
                    [$0.title, $0.artistNames.joined(separator: " "), $0.albumTitle]
                        .joined(separator: " ")
                        .prettifyNormalized.contains(needle)
                }.prefix(100))
            }.value
            guard !Task.isCancelled else { return }
            results = found
        }
    }
}

private struct SpotifyStackedTrackArtworks: View {
    @EnvironmentObject private var model: PhoneAppModel
    let tracks: [MusicTrack]

    var body: some View {
        ZStack {
            if tracks.isEmpty {
                Image(systemName: "square.stack")
                    .font(.system(size: 23))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                ForEach(Array(tracks.prefix(3).enumerated()), id: \.element.id) { index, track in
                    TrackArtworkView(track: track, cornerRadius: 3)
                        .frame(width: 34, height: 43)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.65), lineWidth: 1))
                        .offset(x: CGFloat(index) * 4 - 5, y: CGFloat(index) * 2 - 2)
                        .zIndex(Double(index))
                }
            }
        }
        .frame(width: 51, height: 52)
    }
}

private struct SpotifyPlaylistDetailsSheet: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let playlistID: UUID
    @Binding var coverItem: PhotosPickerItem?
    @State private var draftName = ""
    @State private var selectedColor = Color(red: 0.78, green: 0.18, blue: 0.29)
    @State private var useArtworkColor = true

    private let colors = ["E82D48", "A7385A", "395878", "196A58", "604A94", "9C602F"]
    private var playlist: MusicPlaylist? { model.userState.playlists.first { $0.id == playlistID } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Playlist name", text: $draftName)
                }

                Section("Cover") {
                    HStack(spacing: 16) {
                        if let playlist {
                            SpotifyPlaylistArtwork(playlist: playlist)
                                .frame(width: 82, height: 82)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            PhotosPicker(selection: $coverItem, matching: .images) {
                                Label("Change cover", systemImage: "photo")
                            }
                            if playlist?.artworkData != nil {
                                Button("Remove cover", role: .destructive) {
                                    model.setPlaylistArtwork(nil, playlistID: playlistID)
                                }
                            }
                        }
                        .font(PrettifyFont.text(14, weight: .semibold))
                    }
                    .padding(.vertical, 5)
                }

                Section("Header gradient") {
                    Toggle("Match the cover", isOn: $useArtworkColor)
                        .tint(PrettifyTheme.accent)
                    if !useArtworkColor {
                        HStack(spacing: 13) {
                            ForEach(colors, id: \.self) { hex in
                                if let color = Color(prettifyHexString: hex) {
                                    Button { selectedColor = color } label: {
                                        Circle()
                                            .fill(color)
                                            .frame(width: 35, height: 35)
                                            .overlay(Circle().strokeBorder(.white.opacity(0.75), lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.vertical, 7)
                        ColorPicker("Custom color", selection: $selectedColor, supportsOpacity: false)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PrettifyTheme.background)
            .navigationTitle("Name & details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let playlist else { return }
                        if draftName.trimmingCharacters(in: .whitespacesAndNewlines) != playlist.name {
                            model.renamePlaylist(playlistID, to: draftName)
                        }
                        let hex = useArtworkColor ? nil : selectedColor.prettifyHexString
                        if hex != playlist.headerColorHex {
                            model.setPlaylistHeaderColor(hex, playlistID: playlistID)
                        }
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .onAppear {
            guard let playlist else { return }
            draftName = playlist.name
            useArtworkColor = playlist.headerColorHex == nil
            if let hex = playlist.headerColorHex, let color = Color(prettifyHexString: hex) {
                selectedColor = color
            } else if let data = playlist.artworkData {
                Task {
                    let color = await Task.detached(priority: .utility) {
                        UIImage(data: data)?.prettifyAverageColor.prettifyPlaylistHeroColor
                    }.value
                    if let color { selectedColor = Color(uiColor: color) }
                }
            }
        }
    }
}

private struct SpotifyPlaylistTrackCardsSheet: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let playlistID: UUID

    private var tracks: [MusicTrack] {
        guard let playlist = model.userState.playlists.first(where: { $0.id == playlistID }) else { return [] }
        return model.tracks(in: playlist)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(tracks) { track in
                        Button {
                            model.play(track, queue: tracks)
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                TrackArtworkView(track: track, cornerRadius: 5, maxPixelSize: 300)
                                    .frame(width: 72, height: 72)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(track.title)
                                        .font(PrettifyFont.text(17, weight: .semibold))
                                        .lineLimit(1)
                                    Text(track.artistNames.joined(separator: ", "))
                                        .font(PrettifyFont.text(13, weight: .medium))
                                        .foregroundStyle(PrettifyTheme.subtle)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "play.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(PrettifyTheme.accent)
                            }
                            .padding(10)
                            .background(PrettifyTheme.elevated, in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(PrettifyTheme.background)
            .navigationTitle("Songs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private extension Color {
    init?(prettifyHexString: String) {
        let text = prettifyHexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard text.count == 6, let value = Int(text, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255
        )
    }

    var prettifyHexString: String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
    }
}

private extension UIColor {
    var prettifyReleaseHeroColor: UIColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return UIColor(hue: hue, saturation: max(saturation, 0.43), brightness: min(max(brightness, 0.5), 0.74), alpha: 1)
    }

    var prettifyPlaylistHeroColor: UIColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return UIColor(hue: hue, saturation: max(saturation, 0.55), brightness: max(brightness, 0.78), alpha: 1)
    }
}

private struct SpotifyCompactCollectionBar: View {
    let title: String
    let gradientColor: Color
    let onBack: () -> Void
    let onPlay: () -> Void
    var isPlaying = false
    var isCompact = true

    var body: some View {
        HStack {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.14), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.17), lineWidth: 1))
            }
            .accessibilityLabel("Back")
            Spacer(minLength: 12)
            if isCompact {
                Text(title)
                    .font(PrettifyFont.text(18, weight: .bold))
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            if isCompact {
                Button(action: onPlay) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.black)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        .background(PrettifyTheme.accent, in: Circle())
                }
                .buttonStyle(SpotifyPlayButtonStyle())
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background {
            if isCompact {
                LinearGradient(
                    colors: [gradientColor, Color(red: 0.075, green: 0.075, blue: 0.075)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .overlay(Color.black.opacity(0.27))
                .ignoresSafeArea(edges: .top)
            }
        }
    }
}

/// The big green button: play, or pause while this collection is playing.
private struct SpotifyPlayButton: View {
    var isPlaying = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(.black)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 58, height: 58)
                .background(PrettifyTheme.accent, in: Circle())
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        }
        .buttonStyle(SpotifyPlayButtonStyle())
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

/// Spotify's play buttons grow slightly while pressed.
struct SpotifyPlayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 1.06 : 1)
            .brightness(configuration.isPressed ? 0.05 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

private extension UIImage {
    func prettifySquareJPEG() -> Data? {
        let side = min(size.width, size.height)
        let rect = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
        guard let cgImage, let cropped = cgImage.cropping(to: rect.applying(CGAffineTransform(scaleX: scale, y: scale))) else { return jpegData(compressionQuality: 0.82) }
        let image = UIImage(cgImage: cropped, scale: scale, orientation: imageOrientation)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 720))
        let resized = renderer.image { _ in image.draw(in: CGRect(x: 0, y: 0, width: 720, height: 720)) }
        return resized.jpegData(compressionQuality: 0.78)
    }
}
