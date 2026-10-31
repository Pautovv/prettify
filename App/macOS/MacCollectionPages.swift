import SwiftUI

// MARK: - Album

struct MacAlbumPage: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let albumID: String
    @State private var tint = MacPalette.defaultHero
    @State private var pendingDelete: MacPendingDelete?

    var body: some View {
        if let album = model.index.albums[albumID] {
            page(album)
                .task(id: "\(album.id)-\(album.artworkRevision ?? 0)") {
                    let color = await MacArtworkLoader.heroColor(for: album, library: model.library)
                    withAnimation(.easeOut(duration: 0.3)) { tint = color }
                }
                .macDeleteAlert($pendingDelete)
        } else {
            MacMissingPage(kind: "album")
        }
    }

    private func page(_ album: MusicAlbum) -> some View {
        let tracks = model.index.tracks(for: album)
        let hasCustomCover = model.library.customAlbumArtwork[album.id] != nil
        let moreByArtist = (model.index.albumsByArtist[album.artistID] ?? []).filter { $0.id != album.id }

        return MacPageScaffold(title: album.title, tint: tint) {
            MacCollectionHero(kind: album.releaseTypeName, title: album.title, tint: tint) {
                MacEditableCover(label: "Change cover", onChoose: { chooseCover(album) }, onDrop: { model.setAlbumArtwork($0, albumID: album.id) }) {
                    MacAlbumArtwork(album: album, cornerRadius: 0, maxPixelSize: 700)
                }
            } meta: {
                HStack(spacing: 5) {
                    if let artist = model.index.artists[album.artistID] {
                        MacArtistArtwork(artist: artist, maxPixelSize: 80)
                            .frame(width: 24, height: 24)
                            .padding(.trailing, 2)
                    }
                    ForEach(Array(album.allArtistIDs.enumerated()), id: \.offset) { index, artistID in
                        if index > 0 { Text("•") }
                        Button(model.index.artists[artistID]?.name ?? album.artistName) { router.open(.artist(artistID)) }
                            .font(PrettifyFont.text(14, weight: .bold))
                            .buttonStyle(MacLinkButtonStyle(color: .white))
                    }
                    if let year = album.year {
                        Text("•")
                        Text(String(year)).foregroundStyle(.white.opacity(0.75))
                    }
                    Text("•")
                    Text("\(MacFormat.songs(tracks.count)), \(MacFormat.collectionDuration(model.index.duration(of: album)))")
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            MacTintedBody(tint: tint) {
                MacActionBar {
                    Button { router.edit(.album(album.id)) } label: { Image(systemName: "pencil") }
                        .buttonStyle(MacGreenCircleButtonStyle())
                        .help("Edit details")
                    Button { chooseCover(album) } label: { Image(systemName: "photo.on.rectangle") }
                        .buttonStyle(MacCircleButtonStyle(size: 36, iconScale: 0.6))
                        .help("Change cover")
                    Button { Task { _ = await model.importTracks(into: album.id) } } label: { Image(systemName: "plus.circle") }
                        .buttonStyle(MacCircleButtonStyle(size: 36, iconScale: 0.7))
                        .disabled(model.isImporting)
                        .help("Add audio files")
                    MacMoreMenu {
                        Button("Edit details") { router.edit(.album(album.id)) }
                        Button("Change cover…") { chooseCover(album) }
                        Button("Use the cover from the files") { model.setAlbumArtwork(nil, albumID: album.id) }
                            .disabled(!hasCustomCover)
                        Button("Add audio files…") { Task { _ = await model.importTracks(into: album.id) } }
                        Menu("Merge another release into this one") {
                            ForEach(model.library.catalog.albums.filter { $0.id != album.id }) { source in
                                Button("\(source.title) — \(source.artistName)") { model.mergeAlbum(source.id, into: album.id) }
                            }
                        }
                        Divider()
                        Button("Delete from prettify", role: .destructive) {
                            pendingDelete = MacPendingDelete(
                                title: "Delete \"\(album.title)\"?",
                                message: "It disappears from prettify and your iPhone. The audio files on this Mac stay untouched."
                            ) {
                                model.deleteAlbum(id: album.id)
                                router.leave()
                            }
                        }
                    }
                    if model.isImporting {
                        ProgressView().controlSize(.small)
                        Text("Importing audio…").foregroundStyle(MacPalette.subtle)
                    }
                }

                if tracks.isEmpty {
                    Text("No songs yet. Add audio files with the + button.")
                        .foregroundStyle(MacPalette.subtle)
                        .padding(.horizontal, 24)
                } else {
                    MacTrackTable(tracks: tracks, columns: .album) { track in
                        MacTrackMenuItems(track: track)
                        Divider()
                        Button("Delete from prettify", role: .destructive) {
                            pendingDelete = MacPendingDelete(
                                title: "Delete \"\(track.title)\"?",
                                message: "The song disappears from prettify and your iPhone. The audio file stays on this Mac."
                            ) { model.deleteTrack(id: track.id) }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    if let description = album.editorialDescription?.prettifyNilIfEmpty {
                        Text(description)
                            .font(PrettifyFont.text(14, weight: .regular))
                            .foregroundStyle(MacPalette.subtle)
                            .frame(maxWidth: 640, alignment: .leading)
                            .padding(.bottom, 12)
                    }
                    if let year = album.year {
                        Text(String(year)).font(PrettifyFont.text(14, weight: .medium)).foregroundStyle(MacPalette.subtle)
                    }
                    ForEach([album.copyrightNotice, album.recordingNotice].compactMap { $0?.prettifyNilIfEmpty }, id: \.self) { notice in
                        Text(notice).font(PrettifyFont.text(11, weight: .regular)).foregroundStyle(MacPalette.subtle)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 32)

                MacShelf(title: "More by \(album.artistName)", items: moreByArtist,
                         showAll: { router.open(.artist(album.artistID)) }) {
                    MacAlbumCard(album: $0, subtitle: [$0.year.map(String.init), $0.releaseTypeName].compactMap { $0 }.joined(separator: " • "))
                }
                .padding(.horizontal, 12)
                .padding(.top, 40)
            }
        }
    }

    private func chooseCover(_ album: MusicAlbum) {
        if let data = model.chooseImage() { model.setAlbumArtwork(data, albumID: album.id) }
    }
}

// MARK: - Artist

private enum MacDiscographyFilter: String, CaseIterable, Identifiable {
    case albums = "Albums"
    case singles = "Singles and EPs"

    var id: String { rawValue }
}

struct MacArtistPage: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let artistID: String
    @State private var tint = MacPalette.defaultHero
    @State private var showsMorePopular = false
    @State private var discography: MacDiscographyFilter = .albums
    @State private var pendingDelete: MacPendingDelete?

    var body: some View {
        if let artist = model.index.artists[artistID] {
            page(artist)
                .task(id: "\(artist.id)-\(artist.artworkRevision ?? 0)") { await loadTint(artist) }
                .macDeleteAlert($pendingDelete)
        } else {
            MacMissingPage(kind: "artist")
        }
    }

    private func loadTint(_ artist: MusicArtist) async {
        let color: Color
        if let data = model.artistArtwork(artistID: artist.id) {
            let key = "artist-\(artist.id)-\(artist.artworkRevision ?? 0)"
            let image = await MacArtworkLoader.image(data: data, key: key, maxPixelSize: 300)
            color = await MacArtworkLoader.heroColor(image, key: key)
        } else if let album = model.index.albumsByArtist[artist.id]?.first {
            color = await MacArtworkLoader.heroColor(for: album, library: model.library)
        } else {
            color = MacPalette.defaultHero
        }
        withAnimation(.easeOut(duration: 0.3)) { tint = color }
    }

    private func page(_ artist: MusicArtist) -> some View {
        let releases = model.index.albumsByArtist[artist.id] ?? []
        let own = releases.filter { $0.artistID == artist.id }
        let appearsOn = releases.filter { $0.artistID != artist.id }
        let albums = own.filter { ($0.releaseType ?? .album) == .album }
        let singles = own.filter { $0.releaseType == .single || $0.releaseType == .ep }
        let popular = Array(own.flatMap { model.index.tracks(for: $0) }.prefix(10))
        let hasPhoto = model.artistArtwork(artistID: artist.id) != nil
        let verified = artist.isVerifiedByPrettify ?? true
        let filter = albums.isEmpty ? MacDiscographyFilter.singles : (singles.isEmpty ? .albums : discography)

        return MacPageScaffold(title: artist.name, tint: tint, dockAfter: 300) {
            if hasPhoto {
                photoHero(artist, verified: verified)
            } else {
                MacCollectionHero(kind: verified ? "Verified Artist" : "Artist", title: artist.name, tint: tint, circular: true) {
                    MacEditableCover(circular: true, onChoose: { choosePhoto(artist) }, onDrop: { model.setArtistArtwork($0, artistID: artist.id) }) {
                        MacArtistArtwork(artist: artist, maxPixelSize: 600)
                    }
                } meta: {
                    if let listeners = artist.monthlyListeners {
                        Text("\(listeners.formatted()) monthly listeners")
                    } else {
                        Text("\(MacFormat.songs(own.reduce(0) { $0 + $1.trackIDs.count })) · add a photo to fill this header")
                    }
                }
            }

            MacTintedBody(tint: tint) {
                MacActionBar {
                    Button { router.edit(.artist(artist.id)) } label: { Image(systemName: "pencil") }
                        .buttonStyle(MacGreenCircleButtonStyle())
                        .help("Edit details")
                    Button(hasPhoto ? "Change photo" : "Add photo") { choosePhoto(artist) }
                        .buttonStyle(MacPillButtonStyle())
                    MacMoreMenu {
                        Button("Edit details") { router.edit(.artist(artist.id)) }
                        Button("Change photo…") { choosePhoto(artist) }
                        Button("Remove photo") { model.setArtistArtwork(nil, artistID: artist.id) }
                            .disabled(!hasPhoto)
                        Button("Change About photo…") {
                            if let data = model.chooseImage() { model.setArtistAboutArtwork(data, artistID: artist.id) }
                        }
                        Divider()
                        Button("New release by \(artist.name)") {
                            if let id = model.createAlbum(artistID: artist.id) {
                                router.open(.album(id))
                                router.edit(.album(id))
                            }
                        }
                        Menu("Merge another artist into this one") {
                            ForEach(model.library.catalog.artists.filter { $0.id != artist.id }) { source in
                                Button(source.name) { model.mergeArtist(source.id, into: artist.id) }
                            }
                        }
                        Divider()
                        Button("Delete from prettify", role: .destructive) {
                            pendingDelete = MacPendingDelete(
                                title: "Delete \(artist.name)?",
                                message: "Their releases stay in prettify, credited to no artist. Audio files are not touched."
                            ) {
                                model.deleteArtist(id: artist.id)
                                router.leave()
                            }
                        }
                    }
                }

                if !popular.isEmpty {
                    Text("Popular")
                        .prettifyTitle(24)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                    MacTrackTable(tracks: Array(popular.prefix(showsMorePopular ? 10 : 5)), columns: .list, showsHeader: false) {
                        MacTrackMenuItems(track: $0)
                    }
                    if popular.count > 5 {
                        Button(showsMorePopular ? "Show less" : "See more") {
                            withAnimation(.easeOut(duration: 0.2)) { showsMorePopular.toggle() }
                        }
                        .font(PrettifyFont.text(14, weight: .bold))
                        .buttonStyle(MacLinkButtonStyle())
                        .padding(.horizontal, 40)
                        .padding(.top, 12)
                    }
                }

                if !own.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Discography")
                            .prettifyTitle(24)
                            .padding(.horizontal, 12)
                        if !albums.isEmpty, !singles.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(MacDiscographyFilter.allCases) { option in
                                    Button(option.rawValue) { discography = option }
                                        .buttonStyle(MacChipStyle(isSelected: filter == option))
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                        MacShelf(title: "", items: filter == .albums ? albums : singles) {
                            MacAlbumCard(album: $0, subtitle: [$0.year.map(String.init), $0.releaseTypeName].compactMap { $0 }.joined(separator: " • "))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 40)
                }

                MacShelf(title: "Appears On", items: appearsOn) {
                    MacAlbumCard(album: $0, subtitle: [$0.year.map(String.init), $0.releaseTypeName].compactMap { $0 }.joined(separator: " • "))
                }
                .padding(.horizontal, 12)
                .padding(.top, 28)

                aboutCard(artist)
                    .padding(.horizontal, 24)
                    .padding(.top, 36)
            }
        }
    }

    private func photoHero(_ artist: MusicArtist, verified: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            MacEditableCover(label: "Change photo", onChoose: { choosePhoto(artist) }, onDrop: { model.setArtistArtwork($0, artistID: artist.id) }) {
                MacArtistArtwork(artist: artist, circular: false, maxPixelSize: 1800)
                    .frame(maxWidth: .infinity)
                    .frame(height: 400)
                    .clipped()
            }
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                if verified {
                    HStack(spacing: 8) {
                        MacVerifiedBadge(size: 22)
                        Text("Verified Artist").font(PrettifyFont.text(14, weight: .medium))
                    }
                }
                Text(artist.name)
                    .font(PrettifyFont.text(MacFormat.heroTitleSize(artist.name) + 8, weight: .black))
                    .tracking(-MacFormat.heroTitleSize(artist.name) * 0.035)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .shadow(color: .black.opacity(0.25), radius: 12)
                if let listeners = artist.monthlyListeners {
                    Text("\(listeners.formatted()) monthly listeners")
                        .font(PrettifyFont.text(16, weight: .medium))
                }
            }
            .padding(24)
            .allowsHitTesting(false)
        }
        .frame(height: 400)
        .clipShape(Rectangle())
    }

    private func aboutCard(_ artist: MusicArtist) -> some View {
        let aboutData = model.artistAboutArtwork(artistID: artist.id) ?? model.artistArtwork(artistID: artist.id)
        return VStack(alignment: .leading, spacing: 16) {
            Text("About").prettifyTitle(24)
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let aboutData {
                        MacDataArtwork(data: aboutData, cacheKey: "about-\(artist.id)-\(artist.aboutArtworkRevision ?? 0)-\(artist.artworkRevision ?? 0)",
                                       symbol: "music.mic", cornerRadius: 0, maxPixelSize: 1400)
                    } else {
                        LinearGradient(colors: [tint, tint.mix(with: .black, by: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 420)
                .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 8) {
                    if let listeners = artist.monthlyListeners {
                        Text("\(listeners.formatted()) monthly listeners").font(PrettifyFont.text(16, weight: .bold))
                    }
                    Text(artist.biography?.prettifyNilIfEmpty ?? "Add a biography — it shows on the artist page on your iPhone.")
                        .font(PrettifyFont.text(15, weight: .medium))
                        .foregroundStyle(artist.biography?.prettifyNilIfEmpty == nil ? MacPalette.subtle : .white)
                        .lineLimit(3)
                }
                .padding(28)
                .frame(maxWidth: 620, alignment: .leading)
                if let rank = artist.worldRank {
                    VStack(spacing: 0) {
                        Text("#\(rank)").font(PrettifyFont.text(24, weight: .bold))
                        Text("in the world").font(PrettifyFont.text(12, weight: .medium))
                    }
                    .frame(width: 112, height: 112)
                    .background(Circle().fill(MacPalette.verified))
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(maxWidth: 820)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onTapGesture { router.edit(.artist(artist.id)) }
            .help("Edit biography and details")
        }
    }

    private func choosePhoto(_ artist: MusicArtist) {
        if let data = model.chooseImage() { model.setArtistArtwork(data, artistID: artist.id) }
    }
}

// MARK: - Playlist

struct MacPlaylistPage: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let playlistID: UUID
    @ObservedObject var server: LibraryServer
    @State private var tint = MacPalette.defaultHero
    @State private var finder = ""
    @State private var pendingDelete: MacPendingDelete?

    var body: some View {
        if let playlist = server.userState.playlists.first(where: { $0.id == playlistID }) {
            page(playlist)
                .task(id: "\(playlist.id)-\(playlist.trackIDs.first ?? "")-\(playlist.artworkData.map(MacImageDecoding.fingerprint) ?? "")") {
                    await loadTint(playlist)
                }
                .macDeleteAlert($pendingDelete)
        } else {
            MacMissingPage(kind: "playlist")
        }
    }

    private func loadTint(_ playlist: MusicPlaylist) async {
        let color: Color
        if let data = playlist.artworkData {
            let key = "playlist-\(playlist.id)-\(MacImageDecoding.fingerprint(data))"
            let image = await MacArtworkLoader.image(data: data, key: key, maxPixelSize: 300)
            color = await MacArtworkLoader.heroColor(image, key: key)
        } else if let album = playlist.trackIDs.first.flatMap({ model.index.tracks[$0] }).flatMap({ model.index.albums[$0.albumID] }) {
            color = await MacArtworkLoader.heroColor(for: album, library: model.library)
        } else {
            color = MacPalette.defaultHero
        }
        withAnimation(.easeOut(duration: 0.3)) { tint = color }
    }

    private func sorted(_ tracks: [MusicTrack], _ playlist: MusicPlaylist) -> [MusicTrack] {
        switch playlist.sortOrder ?? .custom {
        case .custom: return tracks
        case .title: return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist: return tracks.sorted { ($0.artistNames.first ?? "").localizedStandardCompare($1.artistNames.first ?? "") == .orderedAscending }
        case .album: return tracks.sorted { $0.albumTitle.localizedStandardCompare($1.albumTitle) == .orderedAscending }
        case .dateAdded:
            let dates = playlist.trackAddedAt ?? [:]
            return tracks.sorted { (dates[$0.id] ?? .distantPast) > (dates[$1.id] ?? .distantPast) }
        }
    }

    private func page(_ playlist: MusicPlaylist) -> some View {
        let tracks = sorted(playlist.trackIDs.compactMap { model.index.tracks[$0] }, playlist)
        let duration = tracks.reduce(0) { $0 + $1.duration }

        return MacPageScaffold(title: playlist.name, tint: tint) {
            MacCollectionHero(kind: "Playlist", title: playlist.name, tint: tint) {
                MacEditableCover(onChoose: { chooseCover(playlist) }, onDrop: { setCover($0, playlist) }) {
                    MacPlaylistArtwork(playlist: playlist, cornerRadius: 0, maxPixelSize: 700)
                }
            } meta: {
                HStack(spacing: 5) {
                    MacProfileAvatar(profile: server.userState.profile)
                        .frame(width: 24, height: 24)
                        .padding(.trailing, 2)
                    Text(server.userState.profile.nickname).font(PrettifyFont.text(14, weight: .bold))
                    Text("•")
                    Text(tracks.isEmpty ? "No songs yet" : "\(MacFormat.songs(tracks.count)), \(MacFormat.collectionDuration(duration))")
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            MacTintedBody(tint: tint) {
                MacActionBar {
                    Button { router.edit(.playlist(playlist.id)) } label: { Image(systemName: "pencil") }
                        .buttonStyle(MacGreenCircleButtonStyle())
                        .help("Edit details")
                    Button { toggle(\.isPinned, playlist) } label: {
                        Image(systemName: playlist.isPinned ? "pin.fill" : "pin")
                            .foregroundStyle(playlist.isPinned ? PrettifyTheme.accent : MacPalette.subtle)
                    }
                    .buttonStyle(MacCircleButtonStyle(size: 36, iconScale: 0.6))
                    .help(playlist.isPinned ? "Unpin" : "Pin to the top of Your Library")
                    Button { toggle(\.isDownloaded, playlist) } label: {
                        Image(systemName: playlist.isDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle")
                            .foregroundStyle(playlist.isDownloaded ? PrettifyTheme.accent : MacPalette.subtle)
                    }
                    .buttonStyle(MacCircleButtonStyle(size: 36, iconScale: 0.75))
                    .help(playlist.isDownloaded ? "Downloaded on iPhone" : "Download on iPhone")
                    MacMoreMenu {
                        Button("Edit details") { router.edit(.playlist(playlist.id)) }
                        Button("Change cover…") { chooseCover(playlist) }
                        Button("Remove cover") { setCover(nil, playlist) }
                            .disabled(playlist.artworkData == nil)
                        Divider()
                        Button("Delete", role: .destructive) {
                            pendingDelete = MacPendingDelete(
                                title: "Delete \"\(playlist.name)\"?",
                                message: "It is removed from prettify on this Mac and on your iPhone."
                            ) {
                                model.deletePlaylist(id: playlist.id)
                                router.leave()
                            }
                        }
                    }
                }

                if !tracks.isEmpty {
                    MacTrackTable(tracks: tracks, columns: .playlist, addedAt: playlist.trackAddedAt ?? [:]) { track in
                        MacTrackMenuItems(track: track)
                        Divider()
                        Button("Remove from this playlist") { MacPlaylistActions.remove(track.id, from: playlist, model: model) }
                    }
                }

                finderSection(playlist)
                    .padding(.top, tracks.isEmpty ? 0 : 40)
            }
        }
    }

    /// Spotify's "Let's find something for your playlist".
    private func finderSection(_ playlist: MusicPlaylist) -> some View {
        let query = finder.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = Set(playlist.trackIDs)
        let results = query.isEmpty ? [] : Array(model.library.catalog.tracks.filter {
            !existing.contains($0.id) && ($0.title.localizedStandardContains(query)
                || $0.artistNames.contains { $0.localizedStandardContains(query) }
                || $0.albumTitle.localizedStandardContains(query))
        }.prefix(12))

        return VStack(alignment: .leading, spacing: 16) {
            Rectangle().fill(MacPalette.separator).frame(height: 1)
            Text("Let's find something for your playlist")
                .prettifyTitle(24)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(MacPalette.subtle)
                TextField("", text: $finder, prompt: Text("Search for songs").foregroundStyle(MacPalette.subtle))
                    .textFieldStyle(.plain)
                    .font(PrettifyFont.text(14, weight: .medium))
                if !finder.isEmpty {
                    Button { finder = "" } label: { Image(systemName: "xmark").foregroundStyle(MacPalette.subtle) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(width: 360, height: 40)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.1)))

            VStack(spacing: 0) {
                ForEach(results) { track in
                    MacFinderRow(track: track) { MacPlaylistActions.add(track.id, to: playlist, model: model) }
                }
            }
        }
        .padding(.horizontal, 24)
    }

    private func toggle(_ keyPath: WritableKeyPath<MusicPlaylist, Bool>, _ playlist: MusicPlaylist) {
        guard var latest = server.latestUserState.playlists.first(where: { $0.id == playlist.id }) else { return }
        latest[keyPath: keyPath].toggle()
        model.updatePlaylist(latest)
    }

    private func chooseCover(_ playlist: MusicPlaylist) {
        if let data = model.choosePlaylistCover() { setCover(data, playlist) }
    }

    private func setCover(_ data: Data?, _ playlist: MusicPlaylist) {
        guard var latest = server.latestUserState.playlists.first(where: { $0.id == playlist.id }) else { return }
        latest.artworkData = data.map { MacImageDecoding.squareJPEG($0) ?? $0 }
        model.updatePlaylist(latest)
    }
}

private struct MacFinderRow: View {
    @EnvironmentObject private var model: MacLibraryModel
    let track: MusicTrack
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let album = model.index.albums[track.albumID] {
                    MacAlbumArtwork(album: album, cornerRadius: 4, maxPixelSize: 120)
                } else {
                    MacArtworkPlaceholder()
                }
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(PrettifyFont.text(16, weight: .medium)).lineLimit(1)
                MacArtistLinks(names: track.artistNames, highlighted: hovering)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(track.albumTitle)
                .font(PrettifyFont.text(14, weight: .medium))
                .foregroundStyle(MacPalette.subtle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Add", action: add)
                .buttonStyle(MacPillButtonStyle())
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(hovering ? 0.1 : 0)))
        .onHover { hovering = $0 }
    }
}

// MARK: - Liked Songs

struct MacLikedSongsPage: View {
    @EnvironmentObject private var model: MacLibraryModel
    @ObservedObject var server: LibraryServer
    private let tint = Color(red: 0.31, green: 0.2, blue: 0.75)

    var body: some View {
        let state = server.userState
        let changes = state.likedTrackChanges ?? [:]
        let tracks = state.likedTrackIDs.compactMap { model.index.tracks[$0] }.sorted {
            (changes[$0.id]?.changedAt ?? .distantPast) > (changes[$1.id]?.changedAt ?? .distantPast)
        }
        let addedAt = changes.compactMapValues { $0.isLiked ? $0.changedAt : nil }

        MacPageScaffold(title: "Liked Songs", tint: tint) {
            MacCollectionHero(kind: "Playlist", title: "Liked Songs", tint: tint) {
                MacLikedSongsArtwork(cornerRadius: 0)
            } meta: {
                HStack(spacing: 5) {
                    MacProfileAvatar(profile: state.profile)
                        .frame(width: 24, height: 24)
                        .padding(.trailing, 2)
                    Text(state.profile.nickname).font(PrettifyFont.text(14, weight: .bold))
                    Text("•")
                    Text(MacFormat.songs(tracks.count)).foregroundStyle(.white.opacity(0.75))
                }
            }
            MacTintedBody(tint: tint) {
                Text("Songs you like on your iPhone appear here.")
                    .foregroundStyle(MacPalette.subtle)
                    .padding(24)
                if !tracks.isEmpty {
                    MacTrackTable(tracks: tracks, columns: .playlist, addedAt: addedAt) { MacTrackMenuItems(track: $0) }
                }
            }
        }
    }
}
