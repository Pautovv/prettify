import SwiftUI
import UIKit

/// Sizes of the bar stack that sits permanently at the bottom of the app, so
/// scrolling screens can reserve exactly the right amount of room for it.
enum PrettifyChrome {
    static let tabBarHeight: CGFloat = 54
    static let miniPlayerHeight: CGFloat = 58
    static let miniPlayerGap: CGFloat = 7

    static func height(miniPlayerVisible: Bool) -> CGFloat {
        miniPlayerVisible ? tabBarHeight + miniPlayerHeight + miniPlayerGap : tabBarHeight
    }
}

/// The flat, full-width bar Spotify uses, in place of the floating system one.
struct PrettifyTabBar: View {
    @Binding var selection: AppTab
    /// Tapping the tab you are on goes back to its first page, like Spotify.
    var onReselect: (AppTab) -> Void = { _ in }
    var onCreate: () -> Void = {}

    private static let items: [(tab: AppTab, title: String, icon: String, selectedIcon: String)] = [
        (.home, "Home", "house", "house.fill"),
        (.search, "Search", "magnifyingglass", "magnifyingglass"),
        (.library, "Your Library", "books.vertical", "books.vertical.fill")
    ]

    private let unselected = Color(red: 0.70, green: 0.70, blue: 0.70)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.items, id: \.tab) { item in
                let isSelected = selection == item.tab
                Button {
                    if selection == item.tab {
                        onReselect(item.tab)
                    } else {
                        selection = item.tab
                    }
                } label: {
                    label(title: item.title, icon: isSelected ? item.selectedIcon : item.icon,
                          weight: isSelected ? .semibold : .regular, isSelected: isSelected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityIdentifier("tab.\(item.tab)")
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
            Button(action: onCreate) {
                label(title: "Create", icon: "plus", weight: .light, isSelected: false)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tab.create")
        }
        .frame(height: PrettifyChrome.tabBarHeight)
    }

    private func label(title: String, icon: String, weight: Font.Weight, isSelected: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 23, weight: weight))
                .frame(height: 26)
            Text(title)
                .font(PrettifyFont.text(10.5, weight: isSelected ? .bold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(isSelected ? .white : unselected)
        .frame(maxWidth: .infinity)
        .frame(height: PrettifyChrome.tabBarHeight)
        .contentShape(Rectangle())
    }
}

/// The bar above the tab bar. Tap opens the full player, a horizontal swipe skips,
/// and the tint is pulled from the cover art the way Spotify does it.
struct MiniPlayer: View {
    @EnvironmentObject private var model: PhoneAppModel
    @ObservedObject var player: AudioPlayer
    @State private var tint = Color(red: 0.21, green: 0.21, blue: 0.21)
    @State private var dragOffset: CGFloat = 0
    @State private var isPressed = false
    @State private var likeTaps = 0

    var body: some View {
        if let track = player.currentTrack {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    TrackArtworkView(track: track, cornerRadius: 5, maxPixelSize: 192)
                        .frame(width: 42, height: 42)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(PrettifyFont.text(13, weight: .bold))
                            .lineLimit(1)
                        Text(track.artistNames.joined(separator: ", "))
                            .font(PrettifyFont.text(11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.66))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(track.id)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .opacity))

                    MiniPlayerDevicesIcon(player: player)

                    Button {
                        model.setLiked(track, liked: !model.isLiked(track))
                        likeTaps += 1
                    } label: {
                        SpotifyAddedIcon(isAdded: model.isLiked(track), size: 22, idleColor: .white.opacity(0.9))
                            .frame(width: 36, height: 42)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.isLiked(track) ? "Remove from Liked Songs" : "Add to Liked Songs")
                    .sensoryFeedback(.impact(weight: .light), trigger: likeTaps)

                    Button { player.togglePlayback() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 34, height: 42)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                }
                .padding(.horizontal, 8)
            }
            .frame(height: PrettifyChrome.miniPlayerHeight)
            .animation(.easeOut(duration: 0.25), value: track.id)
            .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .bottom) {
                MiniPlayerProgressLine(clock: player.clock)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 5)
            }
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.09)))
            .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
            .offset(x: dragOffset)
            .scaleEffect(isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.14), value: isPressed)
            .contentShape(Rectangle())
            .highPriorityGesture(skipGesture)
            .onTapGesture { model.playerPresented = true }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("miniPlayer")
            .accessibilityHint("Opens the full player")
            .task(id: track.albumID) {
                guard let album = model.album(id: track.albumID),
                      let image = await model.artworkImage(albumID: album.id, revision: album.artworkRevision, maxPixelSize: 160) else {
                    withAnimation(.easeOut(duration: 0.25)) { tint = Color(red: 0.21, green: 0.21, blue: 0.21) }
                    return
                }
                let color = await Task.detached(priority: .utility) { image.prettifyMiniPlayerTint }.value
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { tint = Color(uiColor: color) }
            }
        }
    }

    private var skipGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                dragOffset = value.translation.width / 2.6
            }
            .onEnded { value in
                let horizontal = value.translation.width
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { dragOffset = 0 }
                guard abs(horizontal) > abs(value.translation.height), abs(horizontal) > 52 else { return }
                if horizontal < 0 { model.playNext() } else { model.playPrevious() }
            }
    }
}

/// Where the sound is going; green when it is not the phone, and a tap opens the
/// system picker for AirPlay and Bluetooth devices.
private struct MiniPlayerDevicesIcon: View {
    @ObservedObject var player: AudioPlayer

    var body: some View {
        Image(systemName: player.isOnBuiltInOutput ? "hifispeaker" : (player.outputProfile == .headphones ? "headphones" : "airplayaudio"))
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(player.isOnBuiltInOutput ? .white.opacity(0.9) : PrettifyTheme.accent)
            .frame(width: 32, height: 42)
            .overlay { AudioOutputRoutePicker(hidesGlyph: true) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Connect to a device")
            .accessibilityValue(player.outputDeviceName)
            .accessibilityAddTraits(.isButton)
    }
}

/// The only part of the mini player that follows the playback position.
private struct MiniPlayerProgressLine: View {
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28))
                Capsule().fill(.white.opacity(0.88)).frame(width: geometry.size.width * clock.progress)
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

extension UIImage {
    /// A deep, readable version of the cover's dominant colour for the mini player.
    var prettifyMiniPlayerTint: UIColor {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        prettifyAverageColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return UIColor(
            hue: hue,
            saturation: min(max(saturation, 0.22), 0.6),
            brightness: min(max(brightness * 1.18, 0.21), 0.36),
            alpha: 1
        )
    }
}
