import SwiftUI
import UniformTypeIdentifiers

// MARK: - Page building blocks

/// A scrolling page whose title docks into a tinted bar once the hero scrolls away.
struct MacPageScaffold<Content: View>: View {
    let title: String
    var tint: Color = MacPalette.defaultHero
    var dockAfter: CGFloat = 260
    @ViewBuilder let content: () -> Content
    @State private var docked: Double = 0

    var body: some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.bottom, 48)
        }
        .onScrollGeometryChange(for: Double.self) { geometry in
            let offset = Double(geometry.contentOffset.y + geometry.contentInsets.top)
            let progress: Double = min(max((offset - Double(dockAfter)) / 60, 0), 1)
            return (progress * 10).rounded() / 10
        } action: { _, value in
            docked = value
        }
        .overlay(alignment: .top) {
            HStack {
                Text(title)
                    .prettifyTitle(22)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 24)
            .frame(height: 64)
            .background(tint.mix(with: .black, by: 0.45))
            .opacity(docked)
            .allowsHitTesting(docked > 0.5)
        }
    }
}

enum MacFormat {
    /// Spotify's "12 songs, 45 min 30 sec" / "about 2 hr" wording.
    static func collectionDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
        if hours > 0 { return minutes > 0 ? "\(hours) hr \(minutes) min" : "\(hours) hr" }
        return rest > 0 ? "\(minutes) min \(rest) sec" : "\(minutes) min"
    }

    static func songs(_ count: Int) -> String {
        count == 1 ? "1 song" : "\(count) songs"
    }

    static func added(_ date: Date?) -> String {
        guard let date else { return "" }
        if Date().timeIntervalSince(date) < 7 * 86_400 {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .full
            return formatter.localizedString(for: date, relativeTo: .now)
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func heroTitleSize(_ title: String) -> CGFloat {
        switch title.count {
        case ..<14: return 86
        case ..<22: return 70
        case ..<34: return 52
        default: return 38
        }
    }
}

/// The cover-and-big-title header of album, playlist and artist pages.
struct MacCollectionHero<Cover: View, Meta: View>: View {
    let kind: String
    let title: String
    let tint: Color
    var coverSize: CGFloat = 232
    var circular = false
    @ViewBuilder let cover: () -> Cover
    @ViewBuilder let meta: () -> Meta

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            cover()
                .frame(width: coverSize, height: coverSize)
                .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
            VStack(alignment: .leading, spacing: 6) {
                Text(kind)
                    .font(PrettifyFont.text(14, weight: .medium))
                Text(title)
                    .font(PrettifyFont.text(MacFormat.heroTitleSize(title), weight: .black))
                    .tracking(-MacFormat.heroTitleSize(title) * 0.035)
                    .lineLimit(2)
                    .minimumScaleFactor(0.45)
                    .padding(.bottom, 6)
                meta()
                    .font(PrettifyFont.text(14, weight: .medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 76)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, minHeight: 340, alignment: .bottomLeading)
        .background(
            LinearGradient(colors: [tint, tint.mix(with: .black, by: 0.3)], startPoint: .top, endPoint: .bottom)
        )
    }
}

/// Everything under the hero sits on a fading continuation of its colour.
struct MacTintedBody<Content: View>: View {
    let tint: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            LinearGradient(colors: [tint.mix(with: .black, by: 0.6), MacPalette.panel], startPoint: .top, endPoint: .bottom)
                .frame(height: 240)
        }
    }
}

struct MacActionBar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 22) {
            content()
            Spacer(minLength: 0)
        }
        .padding(24)
    }
}

/// A cover that shows "Choose photo" on hover and accepts dropped images, like Spotify's edit dialog.
struct MacEditableCover<Cover: View>: View {
    var circular = false
    var label = "Choose photo"
    let onChoose: () -> Void
    let onDrop: (Data) -> Void
    @ViewBuilder let cover: () -> Cover
    @State private var hovering = false
    @State private var dropTargeted = false

    var body: some View {
        Color.clear
            .overlay { cover() }
            .overlay {
                if hovering || dropTargeted {
                    ZStack {
                        Color.black.opacity(0.6)
                        VStack(spacing: 8) {
                            Image(systemName: dropTargeted ? "square.and.arrow.down" : "pencil")
                                .font(.system(size: 40, weight: .light))
                            Text(dropTargeted ? "Drop to use" : label)
                                .font(PrettifyFont.text(15, weight: .bold))
                        }
                        .foregroundStyle(.white)
                    }
                    .transition(.opacity)
                }
            }
            .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
            .contentShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .animation(.easeOut(duration: 0.15), value: dropTargeted)
            .onTapGesture(perform: onChoose)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first, let data = try? Data(contentsOf: url), NSImage(data: data) != nil else { return false }
                onDrop(data)
                return true
            } isTargeted: { dropTargeted = $0 }
            .help("Click or drop an image to change it")
    }
}

/// Spotify's "⋯" button.
struct MacMoreMenu<Items: View>: View {
    var size: CGFloat = 32
    @ViewBuilder let items: () -> Items

    var body: some View {
        Menu {
            items()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: size * 0.75, weight: .bold))
                .foregroundStyle(MacPalette.subtle)
                .frame(width: size + 8, height: size + 8)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More options")
    }
}

struct MacVerifiedBadge: View {
    var size: CGFloat = 24

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, MacPalette.verified)
            .font(.system(size: size))
    }
}

struct MacPendingDelete: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let action: () -> Void
}

extension View {
    func macDeleteAlert(_ pending: Binding<MacPendingDelete?>) -> some View {
        alert(
            pending.wrappedValue?.title ?? "",
            isPresented: Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } }),
            presenting: pending.wrappedValue
        ) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { item.action() }
        } message: { item in
            Text(item.message)
        }
    }
}

struct MacMissingPage: View {
    @EnvironmentObject private var router: MacRouter
    let kind: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(MacPalette.subtle)
            Text("Couldn't find that \(kind)")
                .prettifyTitle(28)
            Text("It may have been deleted or merged.")
                .foregroundStyle(MacPalette.subtle)
            Button("Go home") { router.open(.home) }
                .buttonStyle(MacPillButtonStyle(prominent: true, height: 40))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Shelves and cards

/// One row of cards that shows only as many as fit, like Spotify's home shelves.
struct MacShelf<Item: Identifiable, Card: View>: View {
    let title: String
    let items: [Item]
    var showAll: (() -> Void)?
    @ViewBuilder let card: (Item) -> Card
    @State private var width: CGFloat = 900

    private var columns: Int { max(2, Int((width + 4) / 196)) }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if !title.isEmpty {
                    header
                }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(items.prefix(columns)) { item in
                        card(item).frame(maxWidth: .infinity)
                    }
                    ForEach(0..<max(0, columns - items.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            if let showAll {
                Button(action: showAll) { Text(title).prettifyTitle(24) }
                    .buttonStyle(MacLinkButtonStyle(color: .white))
            } else {
                Text(title).prettifyTitle(24)
            }
            Spacer()
            if let showAll, items.count > columns {
                Button("Show all", action: showAll)
                    .font(PrettifyFont.text(14, weight: .bold))
                    .buttonStyle(MacLinkButtonStyle())
            }
        }
        .padding(.horizontal, 12)
    }
}

/// A Spotify card: cover, bold title, grey subtitle; hover lifts the background and shows the edit button.
struct MacMediaCard<Artwork: View>: View {
    let title: String
    let subtitle: String
    var circular = false
    let open: () -> Void
    var edit: (() -> Void)?
    @ViewBuilder let artwork: () -> Artwork
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            artwork()
                .aspectRatio(1, contentMode: .fit)
                .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 6, style: .continuous)))
                .shadow(color: .black.opacity(0.45), radius: 10, y: 6)
                .overlay(alignment: .bottomTrailing) {
                    if let edit {
                        Button(action: edit) { Image(systemName: "pencil") }
                            .buttonStyle(MacGreenCircleButtonStyle(size: 46))
                            .opacity(hovering ? 1 : 0)
                            .offset(y: hovering ? 0 : 8)
                            .padding(8)
                            .help("Edit details")
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(PrettifyFont.text(15, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(PrettifyFont.text(14, weight: .regular))
                    .foregroundStyle(MacPalette.subtle)
                    .lineLimit(2, reservesSpace: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hovering ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

struct MacAlbumCard: View {
    @EnvironmentObject private var router: MacRouter
    let album: MusicAlbum
    var subtitle: String?

    var body: some View {
        MacMediaCard(
            title: album.title,
            subtitle: subtitle ?? album.artistName,
            open: { router.open(.album(album.id)) },
            edit: { router.edit(.album(album.id)) }
        ) {
            MacAlbumArtwork(album: album, cornerRadius: 0, maxPixelSize: 400)
        }
        .contextMenu { MacAlbumMenuItems(album: album) }
    }
}

struct MacArtistCard: View {
    @EnvironmentObject private var router: MacRouter
    let artist: MusicArtist

    var body: some View {
        MacMediaCard(
            title: artist.name,
            subtitle: "Artist",
            circular: true,
            open: { router.open(.artist(artist.id)) },
            edit: { router.edit(.artist(artist.id)) }
        ) {
            MacArtistArtwork(artist: artist, maxPixelSize: 400)
        }
    }
}

struct MacPlaylistCard: View {
    @EnvironmentObject private var router: MacRouter
    let playlist: MusicPlaylist
    let owner: String

    var body: some View {
        MacMediaCard(
            title: playlist.name,
            subtitle: "By \(owner)",
            open: { router.open(.playlist(playlist.id)) },
            edit: { router.edit(.playlist(playlist.id)) }
        ) {
            MacPlaylistArtwork(playlist: playlist, cornerRadius: 0, maxPixelSize: 400)
        }
    }
}

struct MacAlbumMenuItems: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let album: MusicAlbum

    var body: some View {
        Button("Edit details") { router.edit(.album(album.id)) }
        Button("Change cover…") {
            if let data = model.chooseImage() { model.setAlbumArtwork(data, albumID: album.id) }
        }
        Button("Go to artist") { router.open(.artist(album.artistID)) }
    }
}

struct MacCardGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 280), spacing: 0, alignment: .top)], alignment: .leading, spacing: 4) {
            content()
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - Track table

enum MacTrackColumns {
    /// Album pages: number, title and duration.
    case album
    /// Playlists: cover, album and date added.
    case playlist
    /// Artist "Popular" and search: cover and album, no header.
    case list
}

struct MacTrackTable<RowMenu: View>: View {
    @EnvironmentObject private var router: MacRouter
    let tracks: [MusicTrack]
    let columns: MacTrackColumns
    var addedAt: [String: Date] = [:]
    var showsHeader = true
    @ViewBuilder let rowMenu: (MusicTrack) -> RowMenu

    private enum Row: Identifiable {
        case disc(Int)
        case track(Int, MusicTrack)

        var id: String {
            switch self {
            case .disc(let number): return "disc-\(number)"
            case .track(let index, let track): return "\(index)-\(track.id)"
            }
        }
    }

    private var rows: [Row] {
        let showsDiscs = columns == .album && Set(tracks.map(\.discNumber)).count > 1
        var result: [Row] = []
        var disc: Int?
        for (index, track) in tracks.enumerated() {
            if showsDiscs, track.discNumber != disc {
                disc = track.discNumber
                result.append(.disc(track.discNumber))
            }
            let number = columns == .album && track.trackNumber > 0 ? track.trackNumber : index + 1
            result.append(.track(number, track))
        }
        return result
    }

    @State private var width: CGFloat = 1000

    /// Spotify drops "Date added", then "Album", as the panel narrows.
    private var layout: MacTrackLayout {
        MacTrackLayout(columns: columns, width: width)
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                header
                Rectangle().fill(MacPalette.separator).frame(height: 1).padding(.bottom, 8)
            }
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    switch row {
                    case .disc(let number):
                        HStack(spacing: 16) {
                            Image(systemName: "opticaldisc").frame(width: 24, alignment: .trailing)
                            Text("Disc \(number)").font(PrettifyFont.text(15, weight: .bold))
                            Spacer()
                        }
                        .foregroundStyle(MacPalette.subtle)
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                    case .track(let number, let track):
                        MacTrackRow(
                            number: number,
                            track: track,
                            layout: layout,
                            addedAt: addedAt[track.id],
                            isSelected: router.editing == .track(track.id)
                        ) {
                            rowMenu(track)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Text("#").frame(width: 24, alignment: .trailing)
            Text("Title").frame(maxWidth: .infinity, alignment: .leading)
            if let albumWidth = layout.albumWidth {
                Text("Album").frame(width: albumWidth, alignment: .leading)
            }
            if layout.showsDateAdded {
                Text("Date added").frame(width: MacTrackLayout.dateWidth, alignment: .leading)
            }
            Image(systemName: "clock").frame(width: 110, alignment: .trailing).padding(.trailing, 36)
        }
        .font(PrettifyFont.text(14, weight: .medium))
        .foregroundStyle(MacPalette.subtle)
        .padding(.horizontal, 16)
        .frame(height: 36)
    }
}

struct MacTrackLayout {
    static let dateWidth: CGFloat = 130
    let showsCover: Bool
    let albumWidth: CGFloat?
    let showsDateAdded: Bool

    init(columns: MacTrackColumns, width: CGFloat) {
        let inner = width - 48 - 32
        showsCover = columns != .album
        showsDateAdded = columns == .playlist && inner >= 820
        if columns != .album, inner >= 560 {
            let fixed: CGFloat = 24 + 146 + 16 * 3 + (showsDateAdded ? Self.dateWidth + 16 : 0)
            albumWidth = max(120, (inner - fixed) * 0.4)
        } else {
            albumWidth = nil
        }
    }
}

private struct MacTrackRow<RowMenu: View>: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let number: Int
    let track: MusicTrack
    let layout: MacTrackLayout
    let addedAt: Date?
    let isSelected: Bool
    @ViewBuilder let menu: () -> RowMenu
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 16) {
            ZStack(alignment: .trailing) {
                if hovering {
                    Image(systemName: "pencil")
                        .font(.system(size: 14, weight: .bold))
                } else {
                    Text("\(number)")
                        .font(PrettifyFont.text(15, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? PrettifyTheme.accent : MacPalette.subtle)
                }
            }
            .frame(width: 24, alignment: .trailing)

            HStack(spacing: 12) {
                if layout.showsCover, let album = model.index.albums[track.albumID] {
                    MacAlbumArtwork(album: album, cornerRadius: 4, maxPixelSize: 120)
                        .frame(width: 40, height: 40)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(PrettifyFont.text(16, weight: .medium))
                        .foregroundStyle(isSelected ? PrettifyTheme.accent : .white)
                        .lineLimit(1)
                    MacArtistLinks(names: track.artistNames, highlighted: hovering)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let albumWidth = layout.albumWidth {
                Button(track.albumTitle) { router.open(.album(track.albumID)) }
                    .font(PrettifyFont.text(14, weight: .medium))
                    .lineLimit(1)
                    .buttonStyle(MacLinkButtonStyle(color: hovering ? .white : MacPalette.subtle))
                    .frame(width: albumWidth, alignment: .leading)
            }
            if layout.showsDateAdded {
                Text(MacFormat.added(addedAt))
                    .font(PrettifyFont.text(14, weight: .medium))
                    .foregroundStyle(MacPalette.subtle)
                    .lineLimit(1)
                    .frame(width: MacTrackLayout.dateWidth, alignment: .leading)
            }
            HStack(spacing: 14) {
                if track.hasSyncedLyrics || track.hasLyrics {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MacPalette.subtle.opacity(0.8))
                        .help(track.hasSyncedLyrics ? "Synced lyrics" : "Lyrics")
                }
                Text(track.duration.prettifyClock)
                    .font(PrettifyFont.text(14, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(MacPalette.subtle)
                MacMoreMenu(size: 20) { menu() }
                    .opacity(hovering ? 1 : 0)
            }
            .frame(width: 146, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white.opacity(isSelected ? 0.18 : (hovering ? 0.1 : 0)))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { router.edit(.track(track.id)) }
        .contextMenu { menu() }
    }
}

/// Comma-separated artist names, each linking to its page when one exists.
struct MacArtistLinks: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let names: [String]
    var highlighted = false
    var size: CGFloat = 14

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                if let artist = model.index.artistsByName[name.prettifyNormalized] {
                    Button(name) { router.open(.artist(artist.id)) }
                        .buttonStyle(MacLinkButtonStyle(color: highlighted ? .white : MacPalette.subtle))
                } else {
                    Text(name).foregroundStyle(highlighted ? .white : MacPalette.subtle)
                }
                if index < names.count - 1 {
                    Text(", ").foregroundStyle(highlighted ? .white : MacPalette.subtle)
                }
            }
        }
        .font(PrettifyFont.text(size, weight: .medium))
        .lineLimit(1)
    }
}

/// The items every track's "⋯" menu offers.
struct MacTrackMenuItems: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let track: MusicTrack

    var body: some View {
        Button("Edit track") { router.edit(.track(track.id)) }
        Button("Go to album") { router.open(.album(track.albumID)) }
        if let artist = track.artistNames.first.flatMap({ model.index.artistsByName[$0.prettifyNormalized] }) {
            Button("Go to artist") { router.open(.artist(artist.id)) }
        }
        let playlists = model.server.userState.playlists
        if !playlists.isEmpty {
            Menu("Add to playlist") {
                ForEach(playlists) { playlist in
                    Button(playlist.name) { MacPlaylistActions.add(track.id, to: playlist, model: model) }
                        .disabled(playlist.trackIDs.contains(track.id))
                }
            }
        }
    }
}

enum MacPlaylistActions {
    @MainActor
    static func add(_ trackID: String, to playlist: MusicPlaylist, model: MacLibraryModel) {
        guard var latest = model.server.latestUserState.playlists.first(where: { $0.id == playlist.id }),
              !latest.trackIDs.contains(trackID) else { return }
        latest.trackIDs.append(trackID)
        var dates = latest.trackAddedAt ?? [:]
        dates[trackID] = .now
        latest.trackAddedAt = dates
        model.updatePlaylist(latest)
    }

    @MainActor
    static func remove(_ trackID: String, from playlist: MusicPlaylist, model: MacLibraryModel) {
        guard var latest = model.server.latestUserState.playlists.first(where: { $0.id == playlist.id }) else { return }
        latest.trackIDs.removeAll { $0 == trackID }
        latest.trackAddedAt?.removeValue(forKey: trackID)
        model.updatePlaylist(latest)
    }
}
