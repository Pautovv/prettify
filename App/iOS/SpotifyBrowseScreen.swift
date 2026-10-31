import SwiftUI

/// The coloured cards on the Search tab and the list each one opens.
enum SpotifyBrowseCategory: String, CaseIterable, Identifiable, Hashable {
    case liked
    case downloaded
    case albums
    case singles
    case eps
    case artists
    case recentlyPlayed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liked: return "Liked Songs"
        case .downloaded: return "Downloaded"
        case .albums: return "Albums"
        case .singles: return "Singles"
        case .eps: return "EPs"
        case .artists: return "Artists"
        case .recentlyPlayed: return "Recently played"
        }
    }

    var color: Color {
        switch self {
        case .liked: return Color(red: 0.31, green: 0.24, blue: 0.84)
        case .downloaded: return Color(red: 0.05, green: 0.47, blue: 0.40)
        case .albums: return Color(red: 0.72, green: 0.25, blue: 0.21)
        case .singles: return Color(red: 0.14, green: 0.38, blue: 0.70)
        case .eps: return Color(red: 0.55, green: 0.33, blue: 0.09)
        case .artists: return Color(red: 0.52, green: 0.17, blue: 0.47)
        case .recentlyPlayed: return Color(red: 0.11, green: 0.43, blue: 0.27)
        }
    }

    var releaseType: MusicReleaseType? {
        switch self {
        case .albums: return .album
        case .singles: return .single
        case .eps: return .ep
        default: return nil
        }
    }
}

struct SpotifyBrowseCard: View {
    @EnvironmentObject private var model: PhoneAppModel
    let category: SpotifyBrowseCategory
    let cover: MusicAlbum?

    var body: some View {
        ZStack(alignment: .topLeading) {
            category.color
            Text(category.title)
                .prettifyTitle(17)
                .lineLimit(2)
                .foregroundStyle(.white)
                .padding(12)
            if let cover {
                AlbumArtworkView(album: cover, cornerRadius: 3, maxPixelSize: 240)
                    .frame(width: 66, height: 66)
                    .rotationEffect(.degrees(25))
                    .shadow(color: .black.opacity(0.4), radius: 7, x: -3, y: 4)
                    .offset(x: 16, y: 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .rotationEffect(.degrees(22))
                    .offset(x: -10, y: -8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .frame(height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(category.title)
        .accessibilityIdentifier("browse.\(category.rawValue)")
    }

    private var symbol: String {
        switch category {
        case .liked: return "heart.fill"
        case .downloaded: return "arrow.down.circle.fill"
        case .artists: return "music.mic"
        case .recentlyPlayed: return "clock.fill"
        default: return "opticaldisc.fill"
        }
    }
}

struct SpotifyBrowseScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @Environment(\.dismiss) private var dismiss
    let category: SpotifyBrowseCategory
    @State private var query = ""

    private let columns = [
        GridItem(.flexible(), spacing: 16, alignment: .topLeading),
        GridItem(.flexible(), spacing: 16, alignment: .topLeading)
    ]
    private let surface = Color(red: 0.075, green: 0.075, blue: 0.075)

    var body: some View {
        VStack(spacing: 0) {
            SpotifyPageHeader(title: category.title)
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                TextField("", text: $query, prompt: Text("Find in \(category.title)").foregroundStyle(.white.opacity(0.55)))
                    .font(PrettifyFont.text(15, weight: .medium))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            content
        }
        .background(surface.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                switch category {
                case .artists:
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                        ForEach(artists) { artist in
                            NavigationLink(value: artist) {
                                SpotifyLibraryCellView(
                                    artwork: AnyView(SpotifyArtistArtwork(artist: artist)),
                                    title: artist.name,
                                    subtitle: "Artist",
                                    circular: true
                                )
                            }
                            .buttonStyle(SpotifyPressableCardStyle())
                        }
                    }
                case .downloaded, .recentlyPlayed:
                    ForEach(tracks) { track in
                        SpotifyTrackRow(track: track, queue: tracks, showArtwork: true)
                    }
                default:
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                        ForEach(releases) { album in
                            NavigationLink(value: album) {
                                SpotifyLibraryCellView(
                                    artwork: AnyView(AlbumArtworkView(album: album, cornerRadius: 4, maxPixelSize: 420)),
                                    title: album.title,
                                    subtitle: album.artistName
                                )
                            }
                            .buttonStyle(SpotifyPressableCardStyle())
                        }
                    }
                }

                if isEmpty {
                    ContentUnavailableView(
                        "Nothing here yet",
                        systemImage: "music.note",
                        description: Text(emptyMessage)
                    )
                    .padding(.top, 70)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var isEmpty: Bool {
        switch category {
        case .artists: return artists.isEmpty
        case .downloaded, .recentlyPlayed: return tracks.isEmpty
        default: return releases.isEmpty
        }
    }

    private var emptyMessage: String {
        switch category {
        case .downloaded: return "Songs you download for offline listening show up here."
        case .recentlyPlayed: return "Play something and it will appear here."
        default: return "Nothing in your library matches this yet."
        }
    }

    private var needle: String { query.prettifyNormalized }

    private var releases: [MusicAlbum] {
        let type = category.releaseType ?? .album
        return model.catalog.albums
            .filter { ($0.releaseType ?? .album) == type }
            .filter { needle.isEmpty || "\($0.title) \($0.artistName)".prettifyNormalized.contains(needle) }
            .sorted {
                if $0.year != $1.year { return ($0.year ?? 0) > ($1.year ?? 0) }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }

    private var artists: [MusicArtist] {
        model.catalog.artists
            .filter { needle.isEmpty || $0.name.prettifyNormalized.contains(needle) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var tracks: [MusicTrack] {
        let source: [MusicTrack]
        switch category {
        case .downloaded:
            source = model.catalog.tracks
                .filter { model.downloadedTrackIDs.contains($0.id) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        default:
            source = model.recentlyPlayedTracks
        }
        guard !needle.isEmpty else { return source }
        return source.filter {
            "\($0.title) \($0.artistNames.joined(separator: " "))".prettifyNormalized.contains(needle)
        }
    }
}
