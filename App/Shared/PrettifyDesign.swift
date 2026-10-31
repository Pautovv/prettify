import SwiftUI

enum AppearanceKeys {
    static let accent = "prettify.appearance.accent"
    static let surface = "prettify.appearance.surface"
    static let dynamicPlayerBackground = "prettify.appearance.dynamicPlayerBackground"
    static let artworkCornerRadius = "prettify.appearance.artworkCornerRadius"
    static let libraryLayout = "prettify.appearance.libraryLayout"
    static let compactTrackRows = "prettify.appearance.compactTrackRows"
    static let homeRecent = "prettify.home.shelf.recent"
    static let homeArtists = "prettify.home.shelf.artists"
    static let homeJumpBackIn = "prettify.home.shelf.jumpBackIn"
    static let homePlaylists = "prettify.home.shelf.playlists"
    static let homeMoreLike = "prettify.home.shelf.moreLike"
    static let homeLibrary = "prettify.home.shelf.library"
}

enum PrettifyAccentOption: String, CaseIterable, Identifiable {
    case spotify = "Spotify Green"
    case emerald = "Emerald"
    case ocean = "Ocean"
    case violet = "Violet"
    case rose = "Rose"
    case orange = "Orange"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .spotify: return Color(red: 0.12, green: 0.84, blue: 0.38)
        case .emerald: return Color(red: 0.12, green: 0.78, blue: 0.61)
        case .ocean: return Color(red: 0.18, green: 0.57, blue: 0.98)
        case .violet: return Color(red: 0.55, green: 0.36, blue: 0.96)
        case .rose: return Color(red: 0.96, green: 0.31, blue: 0.53)
        case .orange: return Color(red: 1.00, green: 0.56, blue: 0.18)
        }
    }

    var playerBackground: Color {
        switch self {
        case .spotify: return Color(red: 0.06, green: 0.22, blue: 0.12)
        case .emerald: return Color(red: 0.05, green: 0.21, blue: 0.17)
        case .ocean: return Color(red: 0.06, green: 0.14, blue: 0.28)
        case .violet: return Color(red: 0.14, green: 0.09, blue: 0.27)
        case .rose: return Color(red: 0.27, green: 0.07, blue: 0.13)
        case .orange: return Color(red: 0.29, green: 0.13, blue: 0.04)
        }
    }
}

enum PrettifySurfaceOption: String, CaseIterable, Identifiable {
    case pureBlack = "Pure Black"
    case softBlack = "Soft Black"
    var id: String { rawValue }
    var color: Color {
        self == .pureBlack ? .black : Color(red: 0.035, green: 0.035, blue: 0.035)
    }
}

enum PrettifyLibraryLayout: String, CaseIterable, Identifiable {
    case grid = "Grid"
    case list = "List"
    var id: String { rawValue }
}

enum PrettifyTheme {
    static var accentOption: PrettifyAccentOption {
        PrettifyAccentOption(rawValue: UserDefaults.standard.string(forKey: AppearanceKeys.accent) ?? "") ?? .spotify
    }
    static var accent: Color { accentOption.color }
    static var playerBackground: Color { accentOption.playerBackground }
    static var surfaceOption: PrettifySurfaceOption {
        PrettifySurfaceOption(rawValue: UserDefaults.standard.string(forKey: AppearanceKeys.surface) ?? "") ?? .pureBlack
    }
    static var background: Color { surfaceOption.color }
    static var elevated: Color {
        surfaceOption == .pureBlack ? Color(red: 0.105, green: 0.105, blue: 0.105) : Color(red: 0.13, green: 0.13, blue: 0.13)
    }
    static var elevatedBright: Color {
        surfaceOption == .pureBlack ? Color(red: 0.16, green: 0.16, blue: 0.16) : Color(red: 0.19, green: 0.19, blue: 0.19)
    }
    static let subtle = Color(red: 0.70, green: 0.70, blue: 0.70)
    static let separator = Color.white.opacity(0.10)
    static let cornerRadius: CGFloat = 10
}

struct PrettifyBrandMark: View {
    var color: Color = .white

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                Circle().strokeBorder(color, lineWidth: size * 0.075)
                Circle().strokeBorder(color.opacity(0.9), lineWidth: size * 0.045)
                    .padding(size * 0.14)
                Circle().fill(color)
                    .padding(size * 0.31)
                Circle().fill(Color(red: 0.16, green: 0.16, blue: 0.16))
                    .padding(size * 0.43)
                Capsule().fill(color)
                    .frame(width: size * 0.09, height: size * 0.32)
                    .rotationEffect(.degrees(18))
                    .offset(x: size * 0.29, y: -size * 0.25)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct ArtistDetailSymbol: View {
    let kind: ArtistDetailKind
    var size: CGFloat = 18

    var body: some View {
        Group {
            switch kind {
            case .authenticity:
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(Color(red: 0.72, green: 0.91, blue: 0.76))
            case .releases:
                Image(systemName: "music.note")
                    .foregroundStyle(.white.opacity(0.7))
            case .editorialPlaylists:
                PrettifyBrandMark(color: .white.opacity(0.78))
            case .concerts:
                Image(systemName: "ticket")
                    .foregroundStyle(.white.opacity(0.7))
            case .claimedProfile:
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .font(.system(size: size * 0.92, weight: .regular))
        .frame(width: size, height: size)
    }
}

/// Figtree stands in for Spotify Mix, which is not licensed for other apps; side by
/// side with Spotify screenshots it has the closest letterforms of the free fonts.
enum PrettifyFont {
    static func text(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom(name(for: weight), size: size)
    }

    #if canImport(UIKit)
    static func uiFont(_ size: CGFloat, weight: Font.Weight = .regular) -> UIFont {
        UIFont(name: name(for: weight), size: size) ?? .systemFont(ofSize: size)
    }
    #endif

    /// Spotify sets its titles slightly tighter than the font's default spacing.
    static func tracking(for size: CGFloat) -> CGFloat {
        size >= 20 ? -size * 0.02 : 0
    }

    private static func name(for weight: Font.Weight) -> String {
        switch weight {
        case .black, .heavy: return "Figtree-ExtraBold"
        case .bold: return "Figtree-Bold"
        case .semibold: return "Figtree-SemiBold"
        case .medium: return "Figtree-Medium"
        case .light, .thin, .ultraLight: return "Figtree-Light"
        default: return "Figtree-Regular"
        }
    }
}

extension View {
    /// A Spotify-style title: Figtree with the tighter display spacing.
    func prettifyTitle(_ size: CGFloat, weight: Font.Weight = .bold) -> some View {
        font(PrettifyFont.text(size, weight: weight))
            .tracking(PrettifyFont.tracking(for: size))
    }
}

struct PrettifyBackground: View {
    var body: some View {
        PrettifyTheme.background.ignoresSafeArea()
    }
}

struct ArtworkPlaceholder: View {
    let title: String
    var cornerRadius: CGFloat = 12

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.24), Color(white: 0.11)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func prettifyCard() -> some View {
        self
            .padding(16)
            .background(PrettifyTheme.elevated, in: RoundedRectangle(cornerRadius: PrettifyTheme.cornerRadius, style: .continuous))
    }
}

extension TimeInterval {
    var prettifyClock: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let total = Int(self.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
