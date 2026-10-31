import SwiftUI
import UIKit
import CoreImage
import AVKit

/// Gives the transport controls the small press feedback Spotify has.
private struct PlayerControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.13), value: configuration.isPressed)
    }
}

// This applies only to the player's own scroll view, not to other screens or sheets.
private struct PlayerVerticalScrollLock: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ uiView: Probe, context: Context) { uiView.lockAxes() }

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.lockAxes() }
        }

        func lockAxes() {
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    scroll.isDirectionalLockEnabled = true
                    scroll.alwaysBounceHorizontal = false
                    scroll.alwaysBounceVertical = false
                    scroll.bounces = false
                    scroll.showsHorizontalScrollIndicator = false
                    return
                }
                ancestor = view.superview
            }
        }
    }
}

struct NowPlayingView: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: AudioPlayer
    @State private var showLyrics = false
    @State private var showEQ = false
    @State private var showQueue = false
    @State private var showingActions = false
    @State private var afterActions: (() -> Void)?
    @State private var artworkImage: UIImage?
    @State private var lyricsPayload = LyricsPayload(plain: nil, synced: [])
    @State private var backgroundColor = Color(red: 0.28, green: 0.10, blue: 0.12)
    @State private var lyricsColor = Color(red: 0.39, green: 0.33, blue: 0.95)
    @State private var artworkAverageColor: UIColor?
    @State private var isPlayerAtTop = true
    @State private var dismissDragStartedAtTop: Bool?
    @State private var artworkDrag: CGFloat = 0
    @State private var likeTaps = 0
    @AppStorage(AppearanceKeys.dynamicPlayerBackground) private var dynamicPlayerBackground = true
    @AppStorage(AppearanceKeys.artworkCornerRadius) private var artworkCornerRadius = 6.0
    @AppStorage(AppearanceKeys.accent) private var accent = PrettifyAccentOption.spotify.rawValue
    @AppStorage(AppearanceKeys.surface) private var surface = PrettifySurfaceOption.pureBlack.rawValue

    private var artist: MusicArtist? {
        guard let track = player.currentTrack,
              let album = model.album(id: track.albumID) else { return nil }
        return model.artist(id: album.artistID)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { viewport in
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: backgroundColor, location: 0),
                        .init(color: backgroundColor.opacity(0.93), location: 0.28),
                        .init(color: backgroundColor.opacity(0.72), location: 0.57),
                        .init(color: Color(red: 0.075, green: 0.07, blue: 0.085), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ).ignoresSafeArea()
                RadialGradient(colors: [.white.opacity(0.09), .clear], center: .topLeading, startRadius: 20, endRadius: 450)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                playerHeader
                    .padding(.horizontal, 22)
                ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 44)

                    artwork
                        .frame(width: max(viewport.size.width - 44, 0), height: max(viewport.size.width - 44, 0))
                        .clipShape(RoundedRectangle(cornerRadius: max(artworkCornerRadius, 8), style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: max(artworkCornerRadius, 8), style: .continuous))
                        .shadow(color: .black.opacity(0.28), radius: 28, y: 18)
                        .offset(x: artworkDrag)
                        .rotationEffect(.degrees(Double(artworkDrag) * 0.012))
                        .simultaneousGesture(artworkGesture)

                    Color.clear.frame(height: 47)

                    if let track = player.currentTrack {
                        HStack(alignment: .center, spacing: 14) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(track.title)
                                    .font(PrettifyFont.text(23, weight: .bold))
                                    .lineLimit(1)
                                if let artist {
                                    Button { model.navigate(to: .artist(artist)) } label: {
                                        Text(track.artistNames.joined(separator: ", "))
                                            .font(PrettifyFont.text(15, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.70))
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Text(track.artistNames.joined(separator: ", "))
                                        .font(PrettifyFont.text(15, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.70))
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Button {
                                model.setLiked(track, liked: !model.isLiked(track))
                                likeTaps += 1
                            } label: {
                                SpotifyAddedIcon(isAdded: model.isLiked(track), size: 28)
                            }
                            .buttonStyle(.plain)
                            .sensoryFeedback(.impact(weight: .light), trigger: likeTaps)
                        }
                    }

                    VStack(spacing: 5) {
                        SpotifyProgressSlider(player: player, clock: player.clock)
                        PlayerTimeLabels(clock: player.clock)
                    }
                    .padding(.top, 25)

                    HStack {
                        Button { player.isShuffled.toggle() } label: {
                            Image(systemName: "shuffle")
                                .foregroundStyle(player.isShuffled ? PrettifyTheme.accent : .white)
                                .overlay(alignment: .bottom) {
                                    Circle()
                                        .fill(PrettifyTheme.accent)
                                        .frame(width: 4, height: 4)
                                        .offset(y: 8)
                                        .opacity(player.isShuffled ? 1 : 0)
                                }
                        }
                        .accessibilityLabel("Shuffle")
                        .accessibilityValue(player.isShuffled ? "On" : "Off")
                        Spacer()
                        Button { model.playPrevious() } label: {
                            Image(systemName: "backward.end.fill").font(.system(size: 31, weight: .semibold))
                        }
                        .accessibilityLabel("Previous")
                        Spacer()
                        Button { player.togglePlayback() } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 31, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 70, height: 70)
                                .background(.white, in: Circle())
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                        Spacer()
                        Button { model.playNext() } label: {
                            Image(systemName: "forward.end.fill").font(.system(size: 31, weight: .semibold))
                        }
                        .accessibilityLabel("Next")
                        Spacer()
                        Button {
                            var mode = player.repeatMode
                            mode.advance()
                            player.repeatMode = mode
                        } label: {
                            Image(systemName: player.repeatMode.icon)
                                .foregroundStyle(player.repeatMode == .off ? .white : PrettifyTheme.accent)
                                .overlay(alignment: .bottom) {
                                    Circle()
                                        .fill(PrettifyTheme.accent)
                                        .frame(width: 4, height: 4)
                                        .offset(y: 8)
                                        .opacity(player.repeatMode == .off ? 0 : 1)
                                }
                        }
                        .accessibilityLabel("Repeat")
                        .accessibilityValue(player.repeatMode.rawValue)
                    }
                    .font(.system(size: 20, weight: .medium))
                    .buttonStyle(PlayerControlButtonStyle())
                    .padding(.top, 10)

                    HStack(spacing: 12) {
                        PlayerDevicesButton(player: player)
                        Spacer(minLength: 4)
                        if let track = player.currentTrack {
                            ShareLink(item: "\(track.title) — \(track.artistNames.joined(separator: ", "))") {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 20, weight: .regular))
                            }
                        }
                        Button { showQueue = true } label: { Image(systemName: "text.line.first.and.arrowtriangle.forward") }
                            .accessibilityLabel("Queue")
                            .accessibilityIdentifier("queueButton")
                            .font(.system(size: 20, weight: .regular))
                            .padding(.leading, 18)
                    }
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                    .padding(.top, 22)

                    lyricsCard
                        .padding(.top, 28)
                        .id("playerLyrics")

                    if let artist {
                        PlayerAboutArtistCard(artist: artist)
                            .padding(.top, 16)
                    }
                    if let track = player.currentTrack {
                        PlayerCreditsCard(track: track)
                            .padding(.top, 16)
                    }
                }
                .frame(width: max(viewport.size.width - 44, 0))
                .padding(.horizontal, 22)
                .padding(.bottom, 54)
                .background(PlayerVerticalScrollLock())
                }
                // Content slides softly under the header instead of being cut off.
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 18)
                        Color.black
                    }
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top < 8
                } action: { _, atTop in
                    isPlayerAtTop = atTop
                }
                .frame(width: viewport.size.width)
                .clipped()
                .contentShape(Rectangle())
                .onAppear {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-previewPlayerLyrics") {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(700))
                            scrollProxy.scrollTo("playerLyrics", anchor: .top)
                        }
                    }
                    #endif
                }
                }
                }
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .interactiveDismissDisabled()
        .accessibilityIdentifier("nowPlaying")
        .fullScreenCover(isPresented: $showLyrics) {
            LyricsView(player: player, clock: player.clock, initialPayload: lyricsPayload, initialTrackID: player.currentTrack?.id)
                .environmentObject(model)
        }
        .sheet(isPresented: $showEQ) {
            EqualizerView(player: player)
                .presentationDetents([.large])
        }
        .fullScreenCover(isPresented: $showQueue) {
            QueueView(player: player)
                .environmentObject(model)
        }
        .sheet(isPresented: $showingActions, onDismiss: {
            afterActions?()
            afterActions = nil
        }) {
            if let track = player.currentTrack {
                SpotifyTrackActionsSheet(
                    track: track,
                    playlistID: player.playbackSource.playlistID,
                    playerActions: [
                        .init(title: "View lyrics", symbol: "quote.bubble") { afterActions = { showLyrics = true } },
                        .init(title: "Equalizer", symbol: "slider.vertical.3") { afterActions = { showEQ = true } },
                        .init(title: "Queue", symbol: "text.line.first.and.arrowtriangle.forward") { afterActions = { showQueue = true } }
                    ]
                )
                .environmentObject(model)
            }
        }
        .task(id: player.currentTrack?.albumID) {
            // The previous cover and colours stay until the next ones are ready, then
            // cross-fade — no flash of a placeholder between songs.
            guard let track = player.currentTrack,
                  let album = model.album(id: track.albumID),
                  let image = await model.artworkImage(albumID: track.albumID, revision: album.artworkRevision) else {
                withAnimation(.easeInOut(duration: 0.35)) {
                    artworkImage = nil
                    artworkAverageColor = nil
                    backgroundColor = PrettifyTheme.playerBackground
                }
                return
            }
            let palette = await Task.detached(priority: .utility) {
                (image.prettifyAverageColor, image.prettifyLyricsColor)
            }.value
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                artworkImage = image
                artworkAverageColor = palette.0
                backgroundColor = dynamicPlayerBackground
                    ? Color(uiColor: palette.0)
                    : PrettifyTheme.playerBackground
                lyricsColor = Color(uiColor: palette.1)
            }
        }
        .task(id: player.currentTrack?.id) {
            lyricsPayload = LyricsPayload(plain: nil, synced: [])
            guard let track = player.currentTrack else { return }
            let payload = await model.lyrics(for: track)
            guard !Task.isCancelled, player.currentTrack?.id == track.id else { return }
            lyricsPayload = payload
        }
        .onChange(of: dynamicPlayerBackground) { _, enabled in
            if enabled, let artworkAverageColor {
                backgroundColor = Color(uiColor: artworkAverageColor)
            } else {
                backgroundColor = PrettifyTheme.playerBackground
            }
        }
        .onChange(of: accent) { _, _ in
            if !dynamicPlayerBackground { backgroundColor = PrettifyTheme.playerBackground }
        }
        .onAppear {
            if !dynamicPlayerBackground { backgroundColor = PrettifyTheme.playerBackground }
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-previewQueue") { showQueue = true }
            if arguments.contains("-previewEqualizer") { showEQ = true }
            #endif
        }
    }

    private func close() {
        dismiss()
    }

    /// Drag down from the top dismisses; drag sideways skips, the way Spotify does.
    private var artworkGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                if dismissDragStartedAtTop == nil {
                    dismissDragStartedAtTop = isPlayerAtTop && value.translation.height > abs(value.translation.width) * 2.5
                }
                guard dismissDragStartedAtTop != true,
                      abs(value.translation.width) > abs(value.translation.height) else { return }
                artworkDrag = value.translation.width / 2.3
            }
            .onEnded { value in
                defer { dismissDragStartedAtTop = nil }
                withAnimation(.spring(response: 0.33, dampingFraction: 0.84)) { artworkDrag = 0 }
                if PlayerDismissPolicy.shouldDismiss(startedAtTop: dismissDragStartedAtTop == true,
                    horizontal: value.translation.width, vertical: value.translation.height,
                    velocityY: value.velocity.height) {
                    close()
                    return
                }
                let horizontal = value.translation.width
                guard abs(horizontal) > abs(value.translation.height), abs(horizontal) > 66 else { return }
                if horizontal < 0 { model.playNext() } else { model.playPrevious() }
            }
    }

    private var playerHeader: some View {
        HStack {
            Button(action: close) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 42, height: 42)
            }
            Spacer()
            VStack(spacing: 2) {
                if let caption = player.playbackSource.caption {
                    Text(caption)
                        .font(PrettifyFont.text(9, weight: .semibold))
                        .tracking(0.7)
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(1)
                }
                Text(player.playbackSource.title ?? "")
                    .font(PrettifyFont.text(13, weight: .bold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Spacer()
            Button { showingActions = true } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .regular))
                    .frame(width: 42, height: 42)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More options")
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    private var lyricsCard: some View {
        VStack(alignment: .leading, spacing: 25) {
            HStack {
                Text("Lyrics")
                    .prettifyTitle(20)
                Spacer()
                if let track = player.currentTrack {
                    ShareLink(item: "\(track.title) — \(track.artistNames.joined(separator: ", "))") {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.24), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                Button { showLyrics = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(.black.opacity(0.24), in: Circle())
                }
                .buttonStyle(.plain)
            }
            if !lyricsPayload.synced.isEmpty {
                PlayerLyricsPreview(lines: lyricsPayload.synced, clock: player.clock) { player.seek(to: $0) }
            } else if let plain = lyricsPayload.plain, !plain.isEmpty {
                Text("Lyrics without timestamps")
                    .font(PrettifyFont.text(12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Text(plain.split(separator: "\n").prefix(7).joined(separator: "\n"))
                    .font(PrettifyFont.text(25, weight: .bold))
                    .lineSpacing(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Lyrics aren't available for this song yet.")
                    .font(PrettifyFont.text(17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { showLyrics = true } label: {
                Text("Show full lyrics")
                    .font(PrettifyFont.text(13, weight: .bold))
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .overlay(Capsule().stroke(.white.opacity(0.72)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fullLyricsButton")
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(lyricsColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var artwork: some View {
        if let artworkImage {
            Image(uiImage: artworkImage)
                .resizable()
                .scaledToFill()
                .id(ObjectIdentifier(artworkImage))
                .transition(.opacity)
        } else if let track = player.currentTrack,
                  let album = model.album(id: track.albumID) {
            AlbumArtworkView(album: album, cornerRadius: 16)
        } else {
            ArtworkPlaceholder(title: "prettify", cornerRadius: 16)
        }
    }
}

/// The system AirPlay/Bluetooth picker. With its glyph hidden it becomes an
/// invisible tap target laid over our own icon.
struct AudioOutputRoutePicker: UIViewRepresentable {
    var hidesGlyph = false

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = hidesGlyph ? .clear : .white
        view.activeTintColor = hidesGlyph ? .clear : UIColor(PrettifyTheme.accent)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Spotify's "devices" control: the output icon, plus its name in green once the
/// music is going somewhere other than the phone.
private struct PlayerDevicesButton: View {
    @ObservedObject var player: AudioPlayer

    private var symbol: String {
        if player.isOnBuiltInOutput { return "hifispeaker" }
        if player.outputDeviceName.localizedCaseInsensitiveContains("airpods") { return "airpodspro" }
        return player.outputProfile == .headphones ? "headphones" : "airplayaudio"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .regular))
            if !player.isOnBuiltInOutput {
                Text(player.outputDeviceName)
                    .font(PrettifyFont.text(12, weight: .bold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(player.isOnBuiltInOutput ? .white : PrettifyTheme.accent)
        .frame(minWidth: 36, minHeight: 36, alignment: .leading)
        .overlay { AudioOutputRoutePicker(hidesGlyph: true) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Connect to a device")
        .accessibilityValue(player.outputDeviceName)
        .accessibilityAddTraits(.isButton)
    }
}

/// "About the artist", as Spotify shows it under the lyrics.
private struct PlayerAboutArtistCard: View {
    @EnvironmentObject private var model: PhoneAppModel
    let artist: MusicArtist

    private var subtitle: String {
        if let listeners = artist.monthlyListeners { return "\(listeners.formatted()) monthly listeners" }
        let songs = model.tracks(for: artist).count
        let releases = model.releases(for: artist).count
        return "\(songs) songs • \(releases) releases"
    }

    var body: some View {
        Button { model.navigate(to: .artist(artist)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    SpotifyArtistArtwork(artist: artist, circular: false)
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                        .clipped()
                        .contentShape(Rectangle())
                    LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .center)
                    Text("About the artist")
                        .prettifyTitle(17)
                        .padding(16)
                }
                .frame(height: 220)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(artist.name)
                                .font(PrettifyFont.text(17, weight: .bold))
                            Text(subtitle)
                                .font(PrettifyFont.text(14, weight: .medium))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer(minLength: 10)
                        Button { model.toggleFollow(artist) } label: {
                            Text(model.isFollowing(artist) ? "Following" : "Follow")
                                .font(PrettifyFont.text(13, weight: .bold))
                                .padding(.horizontal, 16)
                                .frame(height: 32)
                                .overlay(Capsule().strokeBorder(.white.opacity(0.6)))
                        }
                        .buttonStyle(SpotifyPressableCardStyle())
                    }
                    if let biography = artist.biography?.prettifyNilIfEmpty {
                        Text(biography)
                            .font(PrettifyFont.text(14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                }
                .padding(16)
            }
            .foregroundStyle(.white)
            .background(Color.black.opacity(0.28))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(SpotifyPressableCardStyle())
    }
}

/// "Credits": who is on the song and where it comes from.
private struct PlayerCreditsCard: View {
    @EnvironmentObject private var model: PhoneAppModel
    let track: MusicTrack

    private var album: MusicAlbum? { model.album(id: track.albumID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Credits")
                .prettifyTitle(17)
            ForEach(Array(track.artistNames.enumerated()), id: \.offset) { index, name in
                credit(name, role: index == 0 ? "Main Artist" : "Featured Artist",
                       artist: model.catalog.artists.first { $0.name.caseInsensitiveCompare(name) == .orderedSame })
            }
            if let album {
                credit(album.title, role: [album.releaseTypeName, album.year.map(String.init)].compactMap { $0 }.joined(separator: " • "),
                       album: album)
            }
            if let genre = (track.genre ?? album?.genre)?.prettifyNilIfEmpty {
                credit(genre, role: "Genre")
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func credit(_ title: String, role: String, artist: MusicArtist? = nil, album: MusicAlbum? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(PrettifyFont.text(16, weight: .semibold))
                    .lineLimit(1)
                Text(role)
                    .font(PrettifyFont.text(13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
            Spacer(minLength: 8)
            if let artist {
                Button { model.toggleFollow(artist) } label: {
                    Text(model.isFollowing(artist) ? "Following" : "Follow")
                        .font(PrettifyFont.text(13, weight: .bold))
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.6)))
                }
                .buttonStyle(SpotifyPressableCardStyle())
            } else if let album {
                Button { model.navigate(to: .album(album)) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Go to album")
            }
        }
    }
}

private struct PlayerTimeLabels: View {
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        HStack {
            Text(clock.time.prettifyClock)
            Spacer()
            Text("-" + max(clock.duration - clock.time, 0).prettifyClock)
        }
        .font(PrettifyFont.text(11, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white.opacity(0.70))
    }
}

/// The lines in the player's lyrics card. Only this follows the clock, so the
/// rest of the player does not redraw with every tick.
private struct PlayerLyricsPreview: View {
    let lines: [LyricLine]
    @ObservedObject var clock: PlaybackClock
    let seek: (TimeInterval) -> Void

    var body: some View {
        let activeIndex = LyricTimeline.activeIndex(in: lines, at: clock.time)
        let activeTime = activeIndex.map { lines[$0].time }
        let range = LyricTimeline.previewRange(count: lines.count, activeIndex: activeIndex, limit: 6)
        // Spotify: sung lines stay white, the current one is white, the ones still
        // to come are dark.
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(lines[range])) { line in
                Text(line.text.isEmpty ? "♪" : line.text)
                    .prettifyTitle(23)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(color(for: line, activeTime: activeTime))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { seek(line.time) }
            }
        }
        .frame(height: 300, alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.25), value: activeTime)
    }

    private func color(for line: LyricLine, activeTime: TimeInterval?) -> Color {
        guard let activeTime else { return .black.opacity(0.55) }
        if line.time == activeTime { return .white }
        return line.time < activeTime ? .white.opacity(0.78) : .black.opacity(0.55)
    }
}

private struct SpotifyProgressSlider: View {
    let player: AudioPlayer
    @ObservedObject var clock: PlaybackClock
    @State private var draggedProgress: CGFloat?

    private var progress: CGFloat { clock.progress }

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let shown = draggedProgress ?? progress
            let isDragging = draggedProgress != nil
            let trackHeight: CGFloat = isDragging ? 6 : 4
            let knob: CGFloat = isDragging ? 14 : 11
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.26)).frame(height: trackHeight)
                Capsule().fill(.white).frame(width: width * shown, height: trackHeight)
                Circle()
                    .fill(.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .offset(x: min(max(width * shown - knob / 2, 0), width - knob))
            }
            .animation(.easeOut(duration: 0.14), value: isDragging)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        draggedProgress = min(max(value.location.x / width, 0), 1)
                    }
                    .onEnded { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        player.seek(to: clock.duration * fraction)
                        draggedProgress = nil
                    }
            )
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(clock.time.prettifyClock)
        .accessibilityAdjustableAction { direction in
            let step: TimeInterval = 15
            player.seek(to: clock.time + (direction == .increment ? step : -step))
        }
    }
}

extension UIImage {
    private static let prettifyColorContext = CIContext(options: [.workingColorSpace: NSNull()])

    /// A vivid card colour from the cover's own hue, as Spotify's lyrics card does.
    /// Mustard yellows read as dirty behind white text, so they lean toward orange,
    /// and near-greyscale covers get a muted slate instead of a random hue.
    var prettifyLyricsColor: UIColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        prettifyAverageColor.getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
        guard saturation > 0.12 else {
            return UIColor(hue: 0.62, saturation: 0.18, brightness: 0.42, alpha: 1)
        }
        let adjusted: CGFloat = (0.1...0.2).contains(hue) ? 0.07 : hue
        // Greens and cyans look heavy at full brightness; keep them a little darker.
        let brightness: CGFloat = (0.22...0.55).contains(adjusted) ? 0.52 : 0.7
        return UIColor(hue: adjusted, saturation: 0.62, brightness: brightness, alpha: 1)
    }

    var prettifyAverageColor: UIColor {
        guard let ciImage = CIImage(image: self) else { return UIColor(red: 0.24, green: 0.10, blue: 0.12, alpha: 1) }
        let extent = ciImage.extent
        let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ciImage, kCIInputExtentKey: CIVector(cgRect: extent)])
        guard let output = filter?.outputImage else { return UIColor(red: 0.24, green: 0.10, blue: 0.12, alpha: 1) }
        var bitmap = [UInt8](repeating: 0, count: 4)
        Self.prettifyColorContext.render(
            output,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )
        let color = UIColor(red: CGFloat(bitmap[0]) / 255, green: CGFloat(bitmap[1]) / 255, blue: CGFloat(bitmap[2]) / 255, alpha: 1)
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return UIColor(hue: hue, saturation: min(max(saturation, 0.38), 0.82), brightness: min(max(brightness * 0.64, 0.18), 0.46), alpha: 1)
    }
}

struct LyricsView: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: AudioPlayer
    @ObservedObject var clock: PlaybackClock
    var initialPayload: LyricsPayload? = nil
    var initialTrackID: String? = nil
    @State private var payload = LyricsPayload(plain: nil, synced: [])
    @State private var backgroundColor = Color(red: 0.45, green: 0.16, blue: 0.18)

    private var currentLineID: String? {
        LyricTimeline.activeIndex(in: payload.synced, at: clock.time).map { payload.synced[$0].id }
    }

    /// Sung lines stay white, the current one is white, the rest are dark.
    private func color(for line: LyricLine) -> Color {
        guard let index = LyricTimeline.activeIndex(in: payload.synced, at: clock.time) else { return .black.opacity(0.5) }
        let active = payload.synced[index]
        if line.id == active.id { return .white }
        return line.time < active.time ? .white.opacity(0.75) : .black.opacity(0.5)
    }

    var body: some View {
        ZStack {
            backgroundColor.ignoresSafeArea()
            VStack(spacing: 0) {
                // Spotify's lyrics page: close on the left, the song in the middle.
                ZStack {
                    VStack(spacing: 2) {
                        Text(player.currentTrack?.title ?? "Lyrics")
                            .font(PrettifyFont.text(15, weight: .bold))
                            .lineLimit(1)
                        Text(player.currentTrack?.artistNames.joined(separator: ", ") ?? "")
                            .font(PrettifyFont.text(13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 60)
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 19, weight: .semibold))
                                .frame(width: 42, height: 42)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close lyrics")
                        Spacer()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                if !payload.synced.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 18) {
                                Color.clear.frame(height: 110)
                                ForEach(payload.synced) { line in
                                    Text(line.text.isEmpty ? "♪" : line.text)
                                        .prettifyTitle(28)
                                        .foregroundStyle(color(for: line))
                                        .animation(.easeOut(duration: 0.2), value: currentLineID)
                                        .id(line.id)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                        .onTapGesture { player.seek(to: line.time) }
                                }
                                Color.clear.frame(height: 360)
                            }
                            .padding(.horizontal, 18)
                        }
                        .onChange(of: currentLineID, initial: true) { previous, id in
                            guard let id else { return }
                            if previous == nil {
                                Task { @MainActor in
                                    await Task.yield()
                                    proxy.scrollTo(id, anchor: .center)
                                }
                            } else {
                                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
                            }
                        }
                    }
                } else if let plain = payload.plain, !plain.isEmpty {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Lyrics without timestamps")
                                .font(PrettifyFont.text(12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.7))
                            Text(plain)
                            .font(PrettifyFont.text(27, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(18)
                    }
                } else {
                    ContentUnavailableView("Lyrics aren't available", systemImage: "quote.bubble", description: Text("This file doesn't contain saved lyrics."))
                }

                VStack(spacing: 6) {
                    SpotifyProgressSlider(player: player, clock: clock)
                    PlayerTimeLabels(clock: clock)
                    Button { player.togglePlayback() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.black)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 62, height: 62)
                            .background(.white, in: Circle())
                    }
                    .buttonStyle(PlayerControlButtonStyle())
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                    .padding(.top, 4)
                }
                .padding(.horizontal, 22)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background {
                    LinearGradient(colors: [backgroundColor.opacity(0), backgroundColor], startPoint: .top, endPoint: .center)
                        .padding(.top, -40)
                        .ignoresSafeArea(edges: .bottom)
                }
            }
            .foregroundStyle(.white)
        }
        .task(id: player.currentTrack?.id) {
            payload = LyricsPayload(plain: nil, synced: [])
            guard let track = player.currentTrack else { return }
            let loaded: LyricsPayload
            if initialTrackID == track.id, let initialPayload,
               !initialPayload.synced.isEmpty || initialPayload.plain?.prettifyNilIfEmpty != nil {
                loaded = initialPayload
            } else {
                loaded = await model.lyrics(for: track)
            }
            guard !Task.isCancelled, player.currentTrack?.id == track.id else { return }
            payload = loaded
            if let album = model.album(id: track.albumID),
               let image = await model.artworkImage(albumID: track.albumID, revision: album.artworkRevision) {
                guard !Task.isCancelled else { return }
                backgroundColor = Color(uiColor: image.prettifyLyricsColor)
            }
        }
    }
}

struct EqualizerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: AudioPlayer

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Equalizer")
                                .font(PrettifyFont.text(30, weight: .bold))
                            Text("Profile: \(player.outputProfile.displayName)")
                                .font(PrettifyFont.text(14, weight: .medium))
                                .foregroundStyle(PrettifyTheme.subtle)
                        }
                        Spacer()
                        Toggle("", isOn: $player.isEQEnabled)
                            .labelsHidden()
                            .tint(PrettifyTheme.accent)
                    }

                    EqualizerGraph(player: player)
                        .frame(height: 330)
                    .opacity(player.isEQEnabled ? 1 : 0.34)
                    .allowsHitTesting(player.isEQEnabled)

                    HStack(spacing: 7) {
                        Image(systemName: "waveform")
                            .foregroundStyle(PrettifyTheme.accent)
                        Text("Changes are applied to playback instantly")
                            .font(PrettifyFont.text(13, weight: .medium))
                            .foregroundStyle(PrettifyTheme.subtle)
                    }

                    Button("Reset equalizer") { player.resetEQ() }
                        .font(PrettifyFont.text(15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .overlay(Capsule().stroke(Color.white.opacity(0.34), lineWidth: 1))
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
            .background(PrettifyTheme.background)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                }
            }
        }
        .onAppear { player.setSpectrumEnabled(true) }
        .onDisappear { player.setSpectrumEnabled(false) }
    }
}

private struct EqualizerGraph: View {
    @ObservedObject var player: AudioPlayer

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Canvas { context, size in
                    drawGrid(context: &context, size: size)
                    drawSpectrum(context: &context, size: size)
                    drawCurve(context: &context, size: size)
                }
                .opacity(player.isEQEnabled ? 1 : 0.38)

                VStack {
                    Spacer()
                    HStack {
                        ForEach(Array(player.frequencies.enumerated()), id: \.offset) { _, frequency in
                            Text(label(frequency))
                                .font(PrettifyFont.text(9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard player.isEQEnabled else { return }
                        let plotWidth = max(geometry.size.width - 12, 1)
                        let relativeX = min(max(value.location.x - 6, 0), plotWidth)
                        let index = Int(round(relativeX / plotWidth * CGFloat(player.gains.count - 1)))
                        let plotHeight = max(geometry.size.height - 35, 1)
                        let normalized = 1 - min(max(value.location.y / plotHeight, 0), 1)
                        let gain = Float(normalized * 24 - 12)
                        player.setGain(gain, band: index)
                    }
            )
        }
    }

    private func drawGrid(context: inout GraphicsContext, size: CGSize) {
        let height = size.height - 30
        for index in 0...4 {
            let y = height * CGFloat(index) / 4
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(path, with: .color(.white.opacity(index == 2 ? 0.16 : 0.07)), lineWidth: 1)
        }
    }

    private func drawSpectrum(context: inout GraphicsContext, size: CGSize) {
        let height = size.height - 30
        let barWidth = size.width / CGFloat(max(player.spectrum.count, 1))
        for (index, value) in player.spectrum.enumerated() {
            let barHeight = height * CGFloat(value) * 0.72
            let rect = CGRect(
                x: CGFloat(index) * barWidth + 1,
                y: height - barHeight,
                width: max(barWidth - 2, 1),
                height: barHeight
            )
            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(PrettifyTheme.accent.opacity(0.18)))
        }
    }

    private func drawCurve(context: inout GraphicsContext, size: CGSize) {
        let height = size.height - 30
        let width = size.width - 12
        let points = player.gains.enumerated().map { index, gain in
            CGPoint(
                x: 6 + width * CGFloat(index) / CGFloat(max(player.gains.count - 1, 1)),
                y: height * CGFloat(1 - (gain + 12) / 24)
            )
        }
        guard let first = points.first else { return }
        var path = Path()
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        context.stroke(path, with: .color(PrettifyTheme.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        for point in points {
            context.fill(Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)), with: .color(.white))
            context.stroke(Path(ellipseIn: CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)), with: .color(PrettifyTheme.accent), lineWidth: 3)
        }
    }

    private func label(_ frequency: Float) -> String {
        frequency >= 1_000 ? "\(Int(frequency / 1_000))k" : "\(Int(frequency))"
    }
}

private struct QueueView: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: AudioPlayer
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<String> = []
    @State private var tint = Color(red: 0.13, green: 0.13, blue: 0.13)

    private let surface = Color(red: 0.075, green: 0.075, blue: 0.075)

    private var upNext: [MusicTrack] {
        guard player.queue.indices.contains(player.queueIndex) else { return player.queue }
        return Array(player.queue.dropFirst(player.queueIndex + 1))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                List(selection: $selection) {
                    if let current = player.currentQueueTrack {
                        Section {
                            row(current, isCurrent: true)
                                .selectionDisabled()
                        } header: {
                            sectionTitle("Now playing")
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }

                    Section {
                        ForEach(upNext) { track in
                            row(track, isCurrent: false)
                                .tag(track.id)
                        }
                        .onMove(perform: moveUpNext)
                        .onDelete(perform: deleteUpNext)
                    } header: {
                        sectionTitle(player.playbackSourceTitle.map { "Next from: \($0)" } ?? "Next in queue")
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                    Color.clear
                        .frame(height: 70)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, $editMode)
            }
            .background {
                LinearGradient(colors: [tint, surface, surface], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
            .overlay(alignment: .bottom) { bottomBar }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task(id: player.currentTrack?.albumID) {
            guard let track = player.currentTrack,
                  let album = model.album(id: track.albumID),
                  let image = await model.artworkImage(albumID: album.id, revision: album.artworkRevision, maxPixelSize: 160) else { return }
            let color = await Task.detached(priority: .utility) { image.prettifyAverageColor }.value
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { tint = Color(uiColor: color) }
        }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 42, height: 42)
            }
            .accessibilityLabel("Close")
            Spacer()
            Text("Queue")
                .font(PrettifyFont.text(16, weight: .bold))
            Spacer()
            Button {
                withAnimation { editMode = editMode == .active ? .inactive : .active }
                if editMode == .inactive { selection.removeAll() }
            } label: {
                Text(editMode == .active ? "Done" : "Edit")
                    .font(PrettifyFont.text(14, weight: .semibold))
                    .frame(width: 52, height: 42, alignment: .trailing)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(PrettifyFont.text(13, weight: .bold))
            .foregroundStyle(.white.opacity(0.74))
            .textCase(nil)
            .padding(.leading, -4)
            .padding(.top, 10)
    }

    private func row(_ track: MusicTrack, isCurrent: Bool) -> some View {
        Button {
            guard editMode == .inactive else { return }
            model.play(track, queue: player.queue, source: player.playbackSource)
        } label: {
            HStack(spacing: 12) {
                TrackArtworkView(track: track, cornerRadius: 4)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(PrettifyFont.text(15, weight: .semibold))
                        .foregroundStyle(isCurrent ? PrettifyTheme.accent : .white)
                        .lineLimit(1)
                    Text(track.artistNames.joined(separator: ", "))
                        .font(PrettifyFont.text(12, weight: .medium))
                        .foregroundStyle(PrettifyTheme.subtle)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isCurrent && player.isPlaying {
                    NowPlayingBars()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    private var bottomBar: some View {
        HStack(spacing: 26) {
            Button { player.isShuffled.toggle() } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(player.isShuffled ? PrettifyTheme.accent : .white)
            }
            .accessibilityLabel("Shuffle")
            Button {
                var mode = player.repeatMode
                mode.advance()
                player.repeatMode = mode
            } label: {
                Image(systemName: player.repeatMode.icon)
                    .foregroundStyle(player.repeatMode == .off ? .white : PrettifyTheme.accent)
            }
            .accessibilityLabel("Repeat")
            Spacer()
            if editMode == .active, !selection.isEmpty {
                Button(role: .destructive) {
                    removeSelected()
                } label: {
                    Text("Remove \(selection.count)")
                        .font(PrettifyFont.text(13, weight: .bold))
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
            }
        }
        .font(.system(size: 20, weight: .medium))
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(surface.opacity(0.96))
        .overlay(alignment: .top) { Color.white.opacity(0.08).frame(height: 1) }
    }

    /// The list only shows what comes after the current song, so offsets have to be
    /// shifted back into the real queue before they are applied.
    private func moveUpNext(from source: IndexSet, to destination: Int) {
        let offset = player.queueIndex + 1
        player.moveQueueItems(
            from: IndexSet(source.map { $0 + offset }),
            to: destination + offset
        )
        model.savePlaybackState()
    }

    private func deleteUpNext(at offsets: IndexSet) {
        let offset = player.queueIndex + 1
        player.removeQueueItems(at: IndexSet(offsets.map { $0 + offset }))
        model.savePlaybackState()
    }

    private func removeSelected() {
        let offsets = player.queue.enumerated()
            .filter { selection.contains($0.element.id) }
            .map(\.offset)
        player.removeQueueItems(at: IndexSet(offsets))
        selection.removeAll()
        model.savePlaybackState()
    }
}
