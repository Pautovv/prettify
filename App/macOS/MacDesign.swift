import SwiftUI
import AppKit
import CoreImage
import ImageIO

/// Spotify's desktop palette: black window, near-black panels, grey text.
enum MacPalette {
    static let window = Color.black
    static let panel = Color(red: 0.07, green: 0.07, blue: 0.07)
    static let raised = Color(red: 0.12, green: 0.12, blue: 0.12)
    static let hover = Color.white.opacity(0.07)
    static let selected = Color.white.opacity(0.12)
    static let subtle = Color(red: 0.70, green: 0.70, blue: 0.70)
    static let separator = Color.white.opacity(0.08)
    static let field = Color.white.opacity(0.07)
    static let defaultHero = Color(red: 0.33, green: 0.33, blue: 0.36)
    static let verified = Color(red: 0.24, green: 0.56, blue: 0.97)
}

/// Decoded covers, shared by every view so scrolling never re-reads audio files.
@MainActor
final class MacArtworkCache {
    static let shared = MacArtworkCache()
    private let images = NSCache<NSString, NSImage>()
    private let colors = NSCache<NSString, NSColor>()

    private init() {
        images.countLimit = 600
        colors.countLimit = 600
    }

    func image(for key: String) -> NSImage? { images.object(forKey: key as NSString) }
    func store(_ image: NSImage, for key: String) { images.setObject(image, forKey: key as NSString) }
    func color(for key: String) -> NSColor? { colors.object(forKey: key as NSString) }
    func store(_ color: NSColor, for key: String) { colors.setObject(color, forKey: key as NSString) }
}

enum MacImageDecoding {
    /// A cheap identity for image data that is still being edited and has no revision yet.
    nonisolated static func fingerprint(_ data: Data) -> String {
        "\(data.count)-\(data.prefix(64).hashValue)-\(data.suffix(64).hashValue)"
    }

    /// A display-sized thumbnail; covers are often 3000 px squares.
    nonisolated static func thumbnail(_ data: Data, maxPixelSize: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// A centred square JPEG, the shape playlist covers are stored in.
    nonisolated static func squareJPEG(_ data: Data, side: Int = 900) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: side * 2
              ] as CFDictionary) else { return nil }
        let edge = min(image.width, image.height)
        guard let square = image.cropping(to: CGRect(x: (image.width - edge) / 2, y: (image.height - edge) / 2, width: edge, height: edge)),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(square, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let output = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: output).representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }

    /// The cover's average colour, deepened so white text stays readable on it.
    nonisolated static func heroColor(_ image: NSImage) -> NSColor {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return NSColor(white: 0.25, alpha: 1)
        }
        let input = CIImage(cgImage: cgImage)
        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input,
            kCIInputExtentKey: CIVector(cgRect: input.extent)
        ])
        var pixel = [UInt8](repeating: 0, count: 4)
        if let output = filter?.outputImage {
            CIContext(options: [.workingColorSpace: NSNull()]).render(
                output, toBitmap: &pixel, rowBytes: 4,
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        }
        let average = NSColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                              blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        average.usingColorSpace(.deviceRGB)?.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        // Black-and-white covers stay grey instead of turning muddy brown.
        let tinted = saturation < 0.12 ? saturation : min(max(saturation, 0.3), 0.75)
        return NSColor(hue: hue, saturation: tinted,
                       brightness: min(max(brightness * 0.9, 0.28), 0.55), alpha: 1)
    }
}

/// Lookups by id and the derived shelves, rebuilt once per published library.
struct MacCatalogIndex {
    let artists: [String: MusicArtist]
    let albums: [String: MusicAlbum]
    let tracks: [String: MusicTrack]
    /// Credited names resolved to artist pages, keyed by `prettifyNormalized`.
    let artistsByName: [String: MusicArtist]
    /// Every release an artist is credited on, newest first.
    let albumsByArtist: [String: [MusicAlbum]]
    let recentlyAdded: [MusicAlbum]
    let genres: [(name: String, albums: [MusicAlbum])]

    init(_ catalog: MusicCatalog) {
        artists = Dictionary(catalog.artists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        albums = Dictionary(catalog.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        tracks = Dictionary(catalog.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        artistsByName = Dictionary(catalog.artists.map { ($0.name.prettifyNormalized, $0) }, uniquingKeysWith: { first, _ in first })

        var byArtist: [String: [MusicAlbum]] = [:]
        for album in catalog.albums {
            for artistID in album.allArtistIDs { byArtist[artistID, default: []].append(album) }
        }
        albumsByArtist = byArtist.mapValues { $0.sorted(by: Self.newestFirst) }

        var addedAt: [String: Int64] = [:]
        for track in catalog.tracks {
            addedAt[track.albumID] = max(addedAt[track.albumID] ?? 0, track.audioRevision ?? 0)
        }
        recentlyAdded = catalog.albums.sorted {
            let left = addedAt[$0.id] ?? 0, right = addedAt[$1.id] ?? 0
            return left == right ? $0.title < $1.title : left > right
        }

        var byGenre: [String: [MusicAlbum]] = [:]
        for album in catalog.albums {
            guard let genre = album.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty else { continue }
            byGenre[genre.capitalized, default: []].append(album)
        }
        genres = byGenre
            .map { (name: $0.key, albums: $0.value.sorted(by: Self.newestFirst)) }
            .sorted { $0.albums.count == $1.albums.count ? $0.name < $1.name : $0.albums.count > $1.albums.count }
    }

    func tracks(for album: MusicAlbum) -> [MusicTrack] {
        album.trackIDs.compactMap { tracks[$0] }
    }

    func duration(of album: MusicAlbum) -> TimeInterval {
        tracks(for: album).reduce(0) { $0 + $1.duration }
    }

    private static func newestFirst(_ left: MusicAlbum, _ right: MusicAlbum) -> Bool {
        let a = left.year ?? 0, b = right.year ?? 0
        return a == b ? left.title < right.title : a > b
    }
}

/// Loads covers off the main thread and remembers them, so pages and rows never block scrolling.
@MainActor
enum MacArtworkLoader {
    static func albumImage(_ album: MusicAlbum, library: IndexedLibrary, maxPixelSize: Int) async -> NSImage? {
        let key = "album-\(album.id)-\(album.artworkRevision ?? 0)-\(maxPixelSize)"
        if let cached = MacArtworkCache.shared.image(for: key) { return cached }
        let albumID = album.id
        let decoded = await Task.detached(priority: .userInitiated) {
            library.artwork(for: albumID).flatMap { MacImageDecoding.thumbnail($0, maxPixelSize: maxPixelSize) }
        }.value
        if let decoded { MacArtworkCache.shared.store(decoded, for: key) }
        return decoded
    }

    static func image(data: Data, key: String, maxPixelSize: Int) async -> NSImage? {
        let cacheKey = "\(key)-\(maxPixelSize)"
        if let cached = MacArtworkCache.shared.image(for: cacheKey) { return cached }
        let decoded = await Task.detached(priority: .userInitiated) {
            MacImageDecoding.thumbnail(data, maxPixelSize: maxPixelSize)
        }.value
        if let decoded { MacArtworkCache.shared.store(decoded, for: cacheKey) }
        return decoded
    }

    static func heroColor(_ image: NSImage?, key: String) async -> Color {
        if let cached = MacArtworkCache.shared.color(for: key) { return Color(nsColor: cached) }
        guard let image else { return MacPalette.defaultHero }
        let color = await Task.detached(priority: .userInitiated) { MacImageDecoding.heroColor(image) }.value
        MacArtworkCache.shared.store(color, for: key)
        return Color(nsColor: color)
    }

    static func heroColor(for album: MusicAlbum, library: IndexedLibrary) async -> Color {
        let image = await albumImage(album, library: library, maxPixelSize: 300)
        return await heroColor(image, key: "album-\(album.id)-\(album.artworkRevision ?? 0)")
    }
}

/// An album cover loaded in the background, with a placeholder until it arrives.
struct MacAlbumArtwork: View {
    @EnvironmentObject private var model: MacLibraryModel
    let album: MusicAlbum
    var cornerRadius: CGFloat = 4
    var maxPixelSize = 600
    @State private var image: NSImage?

    var body: some View {
        MacArtworkFrame(image: image, symbol: "music.note", cornerRadius: cornerRadius)
            .task(id: "\(album.id)-\(album.artworkRevision ?? 0)-\(maxPixelSize)") {
                let loaded = await MacArtworkLoader.albumImage(album, library: model.library, maxPixelSize: maxPixelSize)
                guard !Task.isCancelled else { return }
                if image == nil {
                    withAnimation(.easeOut(duration: 0.18)) { image = loaded }
                } else {
                    image = loaded
                }
            }
    }
}

/// Artwork from raw image data: custom artist photos and playlist covers.
struct MacDataArtwork: View {
    let data: Data?
    /// Changes whenever the image does, so the decoded copy can be reused.
    let cacheKey: String
    var symbol = "music.note"
    var cornerRadius: CGFloat = 4
    var maxPixelSize = 900
    @State private var image: NSImage?

    var body: some View {
        MacArtworkFrame(image: image, symbol: symbol, cornerRadius: cornerRadius)
            .task(id: data == nil ? "none" : "\(cacheKey)-\(maxPixelSize)") {
                guard let data else { image = nil; return }
                let loaded = await MacArtworkLoader.image(data: data, key: cacheKey, maxPixelSize: maxPixelSize)
                guard !Task.isCancelled else { return }
                image = loaded
            }
    }
}

private struct MacArtworkFrame: View {
    let image: NSImage?
    let symbol: String
    let cornerRadius: CGFloat

    var body: some View {
        // Color.clear takes the size it is given, so wide photos crop instead of growing the frame.
        Color.clear
            .overlay {
                MacArtworkPlaceholder(symbol: symbol)
                    .opacity(image == nil ? 1 : 0)
            }
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// The artist's own photo, or their newest cover until one is set.
struct MacArtistArtwork: View {
    @EnvironmentObject private var model: MacLibraryModel
    let artist: MusicArtist
    var circular = true
    var maxPixelSize = 500

    var body: some View {
        Group {
            if let data = model.artistArtwork(artistID: artist.id) {
                MacDataArtwork(data: data, cacheKey: "artist-\(artist.id)-\(artist.artworkRevision ?? 0)",
                               symbol: "music.mic", cornerRadius: 0, maxPixelSize: maxPixelSize)
            } else if let album = model.index.albumsByArtist[artist.id]?.first {
                MacAlbumArtwork(album: album, cornerRadius: 0, maxPixelSize: maxPixelSize)
            } else {
                MacArtworkPlaceholder(symbol: "music.mic")
            }
        }
        .clipShape(circular ? AnyShape(Circle()) : AnyShape(Rectangle()))
        .contentShape(circular ? AnyShape(Circle()) : AnyShape(Rectangle()))
    }
}

/// A custom cover, or Spotify's 2×2 mosaic of the first four releases.
struct MacPlaylistArtwork: View {
    @EnvironmentObject private var model: MacLibraryModel
    let playlist: MusicPlaylist
    var cornerRadius: CGFloat = 4
    var maxPixelSize = 600

    private var albums: [MusicAlbum] {
        var seen = Set<String>()
        var result: [MusicAlbum] = []
        for id in playlist.trackIDs {
            guard let track = model.index.tracks[id], seen.insert(track.albumID).inserted,
                  let album = model.index.albums[track.albumID] else { continue }
            result.append(album)
            if result.count == 4 { break }
        }
        return result
    }

    var body: some View {
        let albums = albums
        Group {
            if let data = playlist.artworkData {
                MacDataArtwork(data: data, cacheKey: "playlist-\(playlist.id)-\(MacImageDecoding.fingerprint(data))",
                               symbol: "music.note.list", cornerRadius: 0, maxPixelSize: maxPixelSize)
            } else if albums.count == 4 {
                GeometryReader { proxy in
                    let half = proxy.size.width / 2
                    let size = max(150, maxPixelSize / 2)
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            MacAlbumArtwork(album: albums[0], cornerRadius: 0, maxPixelSize: size).frame(width: half, height: half)
                            MacAlbumArtwork(album: albums[1], cornerRadius: 0, maxPixelSize: size).frame(width: half, height: half)
                        }
                        HStack(spacing: 0) {
                            MacAlbumArtwork(album: albums[2], cornerRadius: 0, maxPixelSize: size).frame(width: half, height: half)
                            MacAlbumArtwork(album: albums[3], cornerRadius: 0, maxPixelSize: size).frame(width: half, height: half)
                        }
                    }
                }
            } else if let album = albums.first {
                MacAlbumArtwork(album: album, cornerRadius: 0, maxPixelSize: maxPixelSize)
            } else {
                MacArtworkPlaceholder(symbol: "music.note.list")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Spotify's purple-to-white Liked Songs tile.
struct MacLikedSongsArtwork: View {
    var cornerRadius: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [Color(red: 0.27, green: 0.08, blue: 0.83), Color(red: 0.55, green: 0.73, blue: 0.86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "heart.fill")
                    .font(.system(size: proxy.size.width * 0.32, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct MacArtworkPlaceholder: View {
    var symbol = "music.note"

    var body: some View {
        ZStack {
            Color(red: 0.16, green: 0.16, blue: 0.16)
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(MacPalette.subtle)
        }
    }
}

/// A gradient tinted by the cover, as on Spotify's album and playlist pages.
struct MacHeroGradient: View {
    let color: Color

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: color, location: 0),
                .init(color: color.opacity(0.55), location: 0.55),
                .init(color: MacPalette.panel, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Spotify's outlined pill, or the green filled one for the main action.
struct MacPillButtonStyle: ButtonStyle {
    var prominent = false
    var height: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View {
        MacPillBody(configuration: configuration, prominent: prominent, height: height)
    }
}

private struct MacPillBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let height: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(PrettifyFont.text(14, weight: .bold))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(height: height)
            .foregroundStyle(prominent ? Color.black : .white)
            .background {
                if prominent {
                    Capsule().fill(hovering ? PrettifyTheme.accent.mix(with: .white, by: 0.12) : PrettifyTheme.accent)
                } else {
                    Capsule(style: .circular).inset(by: 0.5).stroke(Color.white.opacity(hovering ? 1 : 0.5), lineWidth: 1)
                }
            }
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : (hovering && isEnabled ? 1.03 : 1))
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// A round icon button like Spotify's top-bar and action-bar controls.
struct MacCircleButtonStyle: ButtonStyle {
    var size: CGFloat = 32
    /// A dark disc behind the icon, for buttons that sit on artwork.
    var filled = false
    var iconScale: CGFloat = 0.5

    func makeBody(configuration: Configuration) -> some View {
        MacCircleBody(configuration: configuration, size: size, filled: filled, iconScale: iconScale)
    }
}

private struct MacCircleBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let filled: Bool
    let iconScale: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: size * iconScale, weight: .semibold))
            .foregroundStyle(isEnabled ? (hovering || filled ? Color.white : MacPalette.subtle) : Color.white.opacity(0.25))
            .frame(width: size, height: size)
            .background(Circle().fill(filled ? Color.black.opacity(0.6) : Color.white.opacity(hovering && isEnabled ? 0.08 : 0)))
            .scaleEffect(configuration.isPressed ? 0.92 : (hovering && isEnabled ? 1.05 : 1))
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// The big green circle Spotify uses for Play; here it opens the editor.
struct MacGreenCircleButtonStyle: ButtonStyle {
    var size: CGFloat = 56

    func makeBody(configuration: Configuration) -> some View {
        MacGreenCircleBody(configuration: configuration, size: size)
    }
}

private struct MacGreenCircleBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: size, height: size)
            .background(Circle().fill(hovering ? PrettifyTheme.accent.mix(with: .white, by: 0.12) : PrettifyTheme.accent))
            .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
            .scaleEffect(configuration.isPressed ? 0.95 : (hovering ? 1.04 : 1))
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Plain content that dips slightly when pressed.
struct MacPressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Spotify's filter chips: grey capsules, white when selected.
struct MacChipStyle: ButtonStyle {
    var isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        MacChipBody(configuration: configuration, isSelected: isSelected)
    }
}

private struct MacChipBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(PrettifyFont.text(14, weight: .medium))
            .foregroundStyle(isSelected ? Color.black : .white)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(isSelected ? Color.white : Color(white: hovering ? 0.2 : 0.14)))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// Text that underlines on hover, like Spotify's artist and album links.
struct MacLinkButtonStyle: ButtonStyle {
    var color: Color = MacPalette.subtle
    var hoverColor: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        MacLinkBody(configuration: configuration, color: color, hoverColor: hoverColor)
    }
}

private struct MacLinkBody: View {
    let configuration: ButtonStyleConfiguration
    let color: Color
    let hoverColor: Color
    @State private var hovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(hovering ? hoverColor : color)
            .underline(hovering)
            .onHover { hovering = $0 }
    }
}

/// Highlights a row while the pointer is over it.
struct MacHoverRow: ViewModifier {
    var isSelected = false
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? MacPalette.selected : (isHovering ? MacPalette.hover : .clear))
            )
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.1), value: isHovering)
    }
}

extension View {
    func macHoverRow(selected: Bool = false) -> some View {
        modifier(MacHoverRow(isSelected: selected))
    }
}
