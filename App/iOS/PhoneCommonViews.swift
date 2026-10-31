import SwiftUI
import UIKit

/// Album cover with a graceful placeholder, used wherever artwork appears.
struct AlbumArtworkView: View {
    @EnvironmentObject private var model: PhoneAppModel
    let album: MusicAlbum
    var cornerRadius: CGFloat = 12
    var maxPixelSize = 1_100
    @State private var image: UIImage?

    init(album: MusicAlbum, cornerRadius: CGFloat = 12, maxPixelSize: Int = 1_100) {
        self.album = album
        self.cornerRadius = cornerRadius
        self.maxPixelSize = maxPixelSize
        // A cover already in memory is drawn on the first frame: no placeholder flash.
        _image = State(initialValue: PhoneAppModel.cachedArtwork(
            albumID: album.id, revision: album.artworkRevision, maxPixelSize: maxPixelSize))
    }

    var body: some View {
        ZStack {
            ArtworkPlaceholder(title: album.title, cornerRadius: cornerRadius)
                .opacity(image == nil ? 1 : 0)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .transition(.opacity)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .task(id: "\(album.id)-\(album.artworkRevision ?? 0)-\(maxPixelSize)") {
            if let cached = PhoneAppModel.cachedArtwork(albumID: album.id, revision: album.artworkRevision,
                                                        maxPixelSize: maxPixelSize) {
                if image !== cached { image = cached }
                return
            }
            let loaded = await model.artworkImage(albumID: album.id, revision: album.artworkRevision, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}

/// Artwork for a song. Keeps the same footprint when the album is missing from the
/// catalog, so rows never change height while a sync is in flight.
struct TrackArtworkView: View {
    @EnvironmentObject private var model: PhoneAppModel
    let track: MusicTrack
    var cornerRadius: CGFloat = 4
    var maxPixelSize = 192

    var body: some View {
        if let album = model.album(id: track.albumID) {
            AlbumArtworkView(album: album, cornerRadius: cornerRadius, maxPixelSize: maxPixelSize)
        } else {
            ArtworkPlaceholder(title: track.title, cornerRadius: cornerRadius)
        }
    }
}

/// The bouncing bars Spotify draws next to the song that is playing. Driven by the
/// clock rather than a repeating animation, so a parent that redraws often — the
/// queue, which follows playback progress — cannot keep restarting it.
struct NowPlayingBars: View {
    var color: Color = PrettifyTheme.accent
    var isAnimating = true
    var height: CGFloat = 14

    private let speeds: [Double] = [5.9, 8.3, 4.7, 7.1]
    private let phases: [Double] = [0, 1.9, 3.4, 0.8]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isAnimating)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.8) {
                ForEach(speeds.indices, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(width: 2.3, height: barHeight(at: time, index: index))
                }
            }
            .frame(width: 16, height: height, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    private func barHeight(at time: TimeInterval, index: Int) -> CGFloat {
        guard isAnimating else { return height * 0.2 }
        let wave = 0.5 + 0.5 * sin(time * speeds[index] + phases[index])
        return height * (0.22 + 0.78 * wave)
    }
}

struct ConnectionPill: View {
    let state: PhoneAppModel.ConnectionState

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
        }
        .font(PrettifyFont.text(12, weight: .medium))
        .foregroundStyle(.secondary)
    }

    private var color: Color {
        switch state {
        case .online: return PrettifyTheme.accent
        case .syncing, .searching: return .orange
        case .failed: return .red
        case .offline: return .secondary
        }
    }

    private var label: String {
        switch state {
        case .online: return "Mac connected"
        case .syncing: return "Syncing…"
        case .searching: return "Looking for your Mac…"
        case .failed(let message): return message
        case .offline: return "Offline"
        }
    }
}

struct AddToPlaylistSheet: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let track: MusicTrack
    @State private var query = ""
    @State private var creatingPlaylist = false
    @State private var newPlaylistName = ""

    private var playlists: [MusicPlaylist] {
        let needle = query.prettifyNormalized
        let sorted = model.userState.playlists.sorted { $0.updatedAt > $1.updatedAt }
        guard !needle.isEmpty else { return sorted }
        return sorted.filter { $0.name.prettifyNormalized.contains(needle) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 4) {
                    Button { creatingPlaylist = true } label: {
                        HStack(spacing: 13) {
                            Image(systemName: "plus")
                                .font(.system(size: 22, weight: .light))
                                .frame(width: 52, height: 52)
                                .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
                            Text("New playlist")
                                .font(PrettifyFont.text(15, weight: .bold))
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 6)

                    ForEach(playlists) { playlist in
                        Button {
                            model.add(track, to: playlist.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 13) {
                                SpotifyPlaylistArtwork(playlist: playlist)
                                    .frame(width: 52, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(playlist.name)
                                        .font(PrettifyFont.text(15, weight: .semibold))
                                        .lineLimit(1)
                                    Text("\(playlist.trackIDs.count) songs")
                                        .font(PrettifyFont.text(12, weight: .medium))
                                        .foregroundStyle(PrettifyTheme.subtle)
                                }
                                Spacer(minLength: 8)
                                if playlist.trackIDs.contains(track.id) {
                                    SpotifyAddedIcon(isAdded: true, size: 20)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(height: 64)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Color(red: 0.075, green: 0.075, blue: 0.075))
            .foregroundStyle(.white)
            .searchable(text: $query, prompt: "Find a playlist")
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } }
            }
            .alert("New playlist", isPresented: $creatingPlaylist) {
                TextField("Playlist name", text: $newPlaylistName)
                Button("Create") {
                    model.createPlaylist(named: newPlaylistName)
                    if let created = model.userState.playlists.last {
                        model.add(track, to: created.id)
                    }
                    newPlaylistName = ""
                    dismiss()
                }
                Button("Cancel", role: .cancel) { newPlaylistName = "" }
            }
        }
    }
}

/// Spotify's add/added control: an outlined plus, or a green disc with a black tick
/// that pops when it flips.
struct SpotifyAddedIcon: View {
    let isAdded: Bool
    var size: CGFloat = 24
    var idleColor: Color = .white.opacity(0.85)

    var body: some View {
        Group {
            if isAdded {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.black, PrettifyTheme.accent)
            } else {
                Image(systemName: "plus.circle")
                    .foregroundStyle(idleColor)
            }
        }
        .font(.system(size: size, weight: .regular))
        .contentTransition(.symbolEffect(.replace.downUp))
        .symbolEffect(.bounce, value: isAdded)
    }
}

/// The sheet Spotify opens from a song's "⋯": the song on top, actions below.
struct SpotifyTrackActionsSheet: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let track: MusicTrack
    /// Set when the song is shown inside one of the user's playlists.
    var playlistID: UUID?
    /// Extra rows the full player adds; each runs after the sheet has closed.
    var playerActions: [PlayerAction] = []
    @State private var addingToPlaylist = false

    struct PlayerAction: Identifiable {
        let title: String
        let symbol: String
        let perform: () -> Void
        var id: String { title }

        init(title: String, symbol: String, perform: @escaping () -> Void) {
            self.title = title
            self.symbol = symbol
            self.perform = perform
        }
    }

    private var album: MusicAlbum? { model.album(id: track.albumID) }
    private var artist: MusicArtist? { album.flatMap { model.artist(id: $0.artistID) } }
    private var playlist: MusicPlaylist? {
        playlistID.flatMap { id in model.userState.playlists.first { $0.id == id } }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                TrackArtworkView(track: track, cornerRadius: 4, maxPixelSize: 192)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(PrettifyFont.text(16, weight: .bold))
                        .lineLimit(1)
                    Text(track.artistNames.joined(separator: ", "))
                        .font(PrettifyFont.text(14, weight: .medium))
                        .foregroundStyle(PrettifyTheme.subtle)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 26)
            .padding(.bottom, 14)

            Divider().overlay(Color.white.opacity(0.1))

            ScrollView {
                VStack(spacing: 0) {
                    action(model.isLiked(track) ? "Remove from Liked Songs" : "Add to Liked Songs",
                           icon: AnyView(SpotifyAddedIcon(isAdded: model.isLiked(track), size: 22, idleColor: .white))) {
                        model.toggleLike(track)
                    }
                    action(playlist == nil ? "Add to playlist" : "Add to other playlist", symbol: "plus.circle") {
                        addingToPlaylist = true
                    }
                    if let playlist {
                        action("Remove from this playlist", symbol: "minus.circle") {
                            model.removeTrackIDs([track.id], from: playlist.id)
                            dismiss()
                        }
                    }
                    action("Play next", symbol: "text.line.first.and.arrowtriangle.forward") {
                        model.playNext(track)
                        dismiss()
                    }
                    action("Add to queue", symbol: "text.line.last.and.arrowtriangle.forward") {
                        model.addToQueue(track)
                        dismiss()
                    }
                    if let album {
                        action("Go to album", symbol: "opticaldisc") {
                            dismiss()
                            model.navigate(to: .album(album))
                        }
                    }
                    if let artist {
                        action("Go to artist", symbol: "person") {
                            dismiss()
                            model.navigate(to: .artist(artist))
                        }
                    }
                    if model.downloadedTrackIDs.contains(track.id) {
                        action("Remove download", symbol: "arrow.down.circle.fill", tint: PrettifyTheme.accent) {
                            model.deleteDownload(track)
                            dismiss()
                        }
                    } else {
                        action("Download", symbol: "arrow.down.circle") {
                            Task { try? await model.download(track) }
                            dismiss()
                        }
                    }
                    ShareLink(item: "\(track.title) — \(track.artistNames.joined(separator: ", "))") {
                        row("Share", icon: AnyView(symbolIcon("square.and.arrow.up", tint: .white)))
                    }
                    .buttonStyle(.plain)
                    ForEach(playerActions) { item in
                        action(item.title, symbol: item.symbol) {
                            item.perform()
                            dismiss()
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .foregroundStyle(.white)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(16)
        .presentationBackground(Color(red: 0.16, green: 0.16, blue: 0.16))
        .sheet(isPresented: $addingToPlaylist) {
            AddToPlaylistSheet(track: track)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func action(_ title: String, symbol: String, tint: Color = .white, perform: @escaping () -> Void) -> some View {
        action(title, icon: AnyView(symbolIcon(symbol, tint: tint)), perform: perform)
    }

    private func action(_ title: String, icon: AnyView, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { row(title, icon: icon) }
            .buttonStyle(SpotifyRowPressStyle())
    }

    private func symbolIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 21, weight: .regular))
            .foregroundStyle(tint)
    }

    private func row(_ title: String, icon: AnyView) -> some View {
        HStack(spacing: 18) {
            icon.frame(width: 28)
            Text(title)
                .font(PrettifyFont.text(16, weight: .semibold))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
        .contentShape(Rectangle())
    }
}

/// The faint highlight Spotify shows while a list row is held.
struct SpotifyRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(configuration.isPressed ? 0.08 : 0))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Spotify's blue rosette with a white tick.
struct SpotifyVerifiedBadge: View {
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color(red: 0.25, green: 0.62, blue: 1.0))
            .font(.system(size: size))
            .accessibilityLabel("Verified")
    }
}
