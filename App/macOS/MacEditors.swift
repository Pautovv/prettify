import SwiftUI

/// The right-hand "Edit details" panel. Typed changes stay a draft until Save (⌘S);
/// covers and photos apply straight away, as in Spotify's own edit dialog.
struct MacEditorPanel: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let target: MacEditTarget
    @ObservedObject var server: LibraryServer

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Edit details")
                        .font(PrettifyFont.text(16, weight: .bold))
                    Text(kind)
                        .font(PrettifyFont.text(13, weight: .medium))
                        .foregroundStyle(MacPalette.subtle)
                }
                Spacer()
                Button { router.closeEditor() } label: { Image(systemName: "xmark") }
                    .buttonStyle(MacCircleButtonStyle(size: 32))
                    .help("Close")
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .frame(height: 60)

            editor
                .id(target)
        }
        .background(MacPalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var kind: String {
        switch target {
        case .artist: return "Artist"
        case .album(let id): return model.index.albums[id]?.releaseTypeName ?? "Release"
        case .track: return "Song"
        case .playlist: return "Playlist"
        }
    }

    @ViewBuilder
    private var editor: some View {
        switch target {
        case .artist(let id):
            if let artist = model.index.artists[id] { MacArtistEditor(source: artist) } else { missing }
        case .album(let id):
            if let album = model.index.albums[id] { MacAlbumEditor(source: album) } else { missing }
        case .track(let id):
            if let track = model.index.tracks[id] { MacTrackEditor(source: track) } else { missing }
        case .playlist(let id):
            if let playlist = server.userState.playlists.first(where: { $0.id == id }) { MacPlaylistEditor(source: playlist) } else { missing }
        }
    }

    private var missing: some View {
        Color.clear.onAppear { router.closeEditor(force: true) }
    }
}

// MARK: - Draft handling

/// Takes the library's new value for every field the user has not touched in the draft,
/// so a cover changed on the page doesn't wipe a half-typed title and vice versa.
struct MacDraftField<Value> {
    let merge: (inout Value, Value, Value) -> Void

    init<Field: Equatable>(_ keyPath: WritableKeyPath<Value, Field>) {
        merge = { draft, original, latest in
            if draft[keyPath: keyPath] == original[keyPath: keyPath] {
                draft[keyPath: keyPath] = latest[keyPath: keyPath]
            }
        }
    }
}

/// Holds the draft, the value it started from, and the saved state shown in the save bar.
struct MacDraft<Value: Equatable> {
    var value: Value
    private(set) var original: Value
    private var awaitingSave = false
    private(set) var savedAt: Date?

    init(_ value: Value) {
        self.value = value
        self.original = value
    }

    var isDirty: Bool { value != original }

    mutating func discard() { value = original }

    mutating func markSaving() {
        awaitingSave = true
        original = value
        savedAt = .now
    }

    /// Call whenever the library publishes a new version of the edited item.
    mutating func receive(_ latest: Value, fields: [MacDraftField<Value>]) {
        if awaitingSave || !isDirty {
            value = latest
        } else {
            for field in fields { field.merge(&value, original, latest) }
        }
        original = latest
        awaitingSave = false
    }
}

// MARK: - Shared editor chrome

private struct MacEditorScroll<Content: View, Bar: View>: View {
    @ViewBuilder let content: () -> Content
    @ViewBuilder let bar: () -> Bar

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    content()
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            bar()
        }
    }
}

private struct MacSaveBar: View {
    let isDirty: Bool
    var canSave = true
    let savedAt: Date?
    var error: String?
    let discard: () -> Void
    let save: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            status
            Spacer(minLength: 4)
            if isDirty {
                Button("Discard", action: discard)
                    .buttonStyle(MacPillButtonStyle())
                    .transition(.opacity)
            }
            Button("Save", action: save)
                .buttonStyle(MacPillButtonStyle(prominent: true))
                .disabled(!isDirty || !canSave)
                .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .background(MacPalette.panel)
        .overlay(alignment: .top) { Rectangle().fill(MacPalette.separator).frame(height: 1) }
        .animation(.easeOut(duration: 0.15), value: isDirty)
    }

    @ViewBuilder
    private var status: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
                .lineLimit(2)
        } else if isDirty {
            HStack(spacing: 6) {
                Circle().fill(Color.orange).frame(width: 7, height: 7)
                Text("Unsaved changes")
            }
            .foregroundStyle(MacPalette.subtle)
        } else if let savedAt, Date().timeIntervalSince(savedAt) < 4 {
            Label("Saved — iPhone updates on its next sync", systemImage: "checkmark.circle.fill")
                .foregroundStyle(PrettifyTheme.accent)
                .lineLimit(2)
        } else {
            Text("Changes save to this Mac")
                .foregroundStyle(MacPalette.subtle.opacity(0.7))
        }
    }
}

private struct MacField<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content

    init(_ label: String, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(PrettifyFont.text(12, weight: .bold))
                .foregroundStyle(MacPalette.subtle)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MacSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(PrettifyFont.text(15, weight: .bold))
            .padding(.top, 8)
    }
}

/// Spotify's dark input: a soft grey well that gains a white outline while focused.
private struct MacInput: ViewModifier {
    var multiline = false
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(PrettifyFont.text(14, weight: .medium))
            .scrollContentBackground(.hidden)
            .focused($focused)
            .padding(.horizontal, multiline ? 6 : 10)
            .padding(.vertical, multiline ? 6 : 0)
            .frame(minHeight: multiline ? nil : 34)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MacPalette.field))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.white.opacity(focused ? 0.65 : 0.08), lineWidth: 1)
            )
            .animation(.easeOut(duration: 0.12), value: focused)
    }
}

/// Placeholder text in the soft grey Spotify uses, rather than the system's bright one.
private func macPrompt(_ text: String) -> Text {
    Text(text).foregroundStyle(MacPalette.subtle.opacity(0.6))
}

private extension View {
    func macInput(multiline: Bool = false) -> some View {
        modifier(MacInput(multiline: multiline))
    }
}

private struct MacTextArea: View {
    @Binding var text: String
    var prompt = ""
    var height: CGFloat = 110
    var monospaced = false

    var body: some View {
        TextEditor(text: $text)
            .font(monospaced ? .system(size: 12, design: .monospaced) : PrettifyFont.text(14, weight: .medium))
            .frame(height: height)
            .macInput(multiline: true)
            .overlay(alignment: .topLeading) {
                if text.isEmpty, !prompt.isEmpty {
                    Text(prompt)
                        .font(PrettifyFont.text(13, weight: .medium))
                        .foregroundStyle(MacPalette.subtle.opacity(0.6))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
    }
}

private extension Binding where Value == String? {
    /// Edits an optional string as plain text, storing empty text as nil.
    var orEmpty: Binding<String> {
        Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0.isEmpty ? nil : $0 })
    }
}

// MARK: - Album

private struct MacAlbumEditor: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let source: MusicAlbum
    @State private var draft: MacDraft<MusicAlbum>

    init(source: MusicAlbum) {
        self.source = source
        _draft = State(initialValue: MacDraft(source))
    }

    private static let fields: [MacDraftField<MusicAlbum>] = [
        .init(\.title), .init(\.artistID), .init(\.artistName), .init(\.additionalArtistIDs), .init(\.releaseType),
        .init(\.year), .init(\.genre), .init(\.artworkTrackID), .init(\.trackIDs), .init(\.editorialDescription),
        .init(\.artworkRevision), .init(\.copyrightNotice), .init(\.recordingNotice)
    ]

    var body: some View {
        MacEditorScroll {
            HStack(alignment: .top, spacing: 14) {
                MacEditableCover(label: "Change cover", onChoose: chooseCover, onDrop: { model.setAlbumArtwork($0, albumID: source.id) }) {
                    MacAlbumArtwork(album: source, cornerRadius: 0, maxPixelSize: 400)
                }
                .frame(width: 140, height: 140)
                .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 8) {
                    Button("Change cover", action: chooseCover)
                        .buttonStyle(MacPillButtonStyle())
                    Button("Use file cover") { model.setAlbumArtwork(nil, albumID: source.id) }
                        .buttonStyle(MacPillButtonStyle())
                        .disabled(model.library.customAlbumArtwork[source.id] == nil)
                    Button("Add audio files") { Task { _ = await model.importTracks(into: source.id) } }
                        .buttonStyle(MacPillButtonStyle())
                        .disabled(model.isImporting)
                }
            }

            MacField("Title") { TextField("", text: $draft.value.title, prompt: macPrompt("Add a title")).macInput() }
            MacField("Artist") {
                Picker("", selection: $draft.value.artistID) {
                    ForEach(model.library.catalog.artists) { artist in Text(artist.name).tag(artist.id) }
                }
                .labelsHidden()
            }
            MacField("Featured artists") {
                Menu {
                    ForEach(model.library.catalog.artists.filter { $0.id != draft.value.artistID }) { artist in
                        Toggle(artist.name, isOn: collaborator(artist.id))
                    }
                } label: {
                    let names = (draft.value.additionalArtistIDs ?? []).compactMap { model.index.artists[$0]?.name }
                    Text(names.isEmpty ? "None" : names.joined(separator: ", ")).lineLimit(1)
                }
            }
            MacField("Type") {
                Picker("", selection: Binding(get: { draft.value.releaseType ?? .album }, set: { draft.value.releaseType = $0 })) {
                    ForEach(MusicReleaseType.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            HStack(spacing: 12) {
                MacField("Year") { TextField("", value: $draft.value.year, format: .number.grouping(.never), prompt: macPrompt("2025")).macInput() }
                    .frame(width: 100)
                MacField("Genre") { TextField("", text: $draft.value.genre.orEmpty, prompt: macPrompt("Hip-hop")).macInput() }
            }
            MacField("Description") {
                MacTextArea(text: $draft.value.editorialDescription.orEmpty, prompt: "A few words about this release", height: 96)
            }
            MacField("Copyright") { TextField("", text: $draft.value.copyrightNotice.orEmpty, prompt: macPrompt("© 2025 Owner")).macInput() }
            MacField("Recording") { TextField("", text: $draft.value.recordingNotice.orEmpty, prompt: macPrompt("℗ 2025 Owner")).macInput() }
            Text("\(MacFormat.songs(source.trackIDs.count)) · edit a song by clicking it in the list")
                .font(PrettifyFont.text(12, weight: .medium))
                .foregroundStyle(MacPalette.subtle)
        } bar: {
            MacSaveBar(
                isDirty: draft.isDirty,
                canSave: draft.value.title.prettifyNilIfEmpty != nil,
                savedAt: draft.savedAt,
                discard: { draft.discard() },
                save: save
            )
        }
        .onChange(of: source) { _, latest in draft.receive(latest, fields: Self.fields) }
        .onChange(of: draft.isDirty, initial: true) { _, dirty in router.editorIsDirty = dirty }
    }

    private func save() {
        draft.markSaving()
        model.updateAlbum(draft.value)
    }

    private func chooseCover() {
        if let data = model.chooseImage() { model.setAlbumArtwork(data, albumID: source.id) }
    }

    private func collaborator(_ artistID: String) -> Binding<Bool> {
        Binding(
            get: { (draft.value.additionalArtistIDs ?? []).contains(artistID) },
            set: { selected in
                var ids = (draft.value.additionalArtistIDs ?? []).filter { $0 != artistID && $0 != draft.value.artistID }
                if selected { ids.append(artistID) }
                draft.value.additionalArtistIDs = ids.isEmpty ? nil : ids
            }
        )
    }
}

// MARK: - Track

private struct MacTrackEditor: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let source: MusicTrack
    @State private var draft: MacDraft<MusicTrack>
    @State private var artists: MacDraft<String>
    @State private var lyrics = MacDraft("")
    @State private var lyricsLoaded = false

    init(source: MusicTrack) {
        self.source = source
        _draft = State(initialValue: MacDraft(source))
        _artists = State(initialValue: MacDraft(source.artistNames.joined(separator: ", ")))
    }

    private static let fields: [MacDraftField<MusicTrack>] = [
        .init(\.title), .init(\.artistNames), .init(\.albumID), .init(\.albumTitle), .init(\.albumArtist), .init(\.year),
        .init(\.genre), .init(\.trackNumber), .init(\.discNumber), .init(\.duration), .init(\.fileExtension),
        .init(\.hasArtwork), .init(\.hasLyrics), .init(\.hasSyncedLyrics), .init(\.fileSize), .init(\.audioRevision)
    ]

    private var isDirty: Bool { draft.isDirty || artists.isDirty || lyrics.isDirty }

    private var parsedArtists: [String] {
        artists.value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        MacEditorScroll {
            if let album = model.index.albums[source.albumID] {
                HStack(spacing: 12) {
                    MacAlbumArtwork(album: album, cornerRadius: 4, maxPixelSize: 160)
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Button(album.title) { router.open(.album(album.id)) }
                            .font(PrettifyFont.text(15, weight: .bold))
                            .buttonStyle(MacLinkButtonStyle(color: .white))
                            .lineLimit(1)
                        Text("\(album.releaseTypeName) • \(album.artistName)")
                            .font(PrettifyFont.text(13, weight: .medium))
                            .foregroundStyle(MacPalette.subtle)
                            .lineLimit(1)
                    }
                }
            }

            MacField("Title") { TextField("", text: $draft.value.title, prompt: macPrompt("Song title")).macInput() }
            MacField("Artists") {
                TextField("", text: $artists.value, prompt: macPrompt("Separate several artists with commas")).macInput()
            }
            MacField("Release") {
                Picker("", selection: $draft.value.albumID) {
                    ForEach(model.index.recentlyAdded) { album in Text("\(album.title) — \(album.artistName)").tag(album.id) }
                }
                .labelsHidden()
            }
            HStack(spacing: 12) {
                MacField("Disc") { TextField("", value: $draft.value.discNumber, format: .number).macInput() }
                MacField("Track") { TextField("", value: $draft.value.trackNumber, format: .number).macInput() }
                MacField("Year") { TextField("", value: $draft.value.year, format: .number.grouping(.never)).macInput() }
            }
            MacField("Genre") { TextField("", text: $draft.value.genre.orEmpty, prompt: macPrompt("Genre")).macInput() }

            HStack(spacing: 18) {
                info("Length", source.duration.prettifyClock)
                info("Format", source.fileExtension.uppercased())
                if let size = source.fileSize {
                    info("Size", ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }
            }

            MacSectionTitle(title: "Lyrics")
            Text(lyrics.value.contains("[") ? "Synced: lines with [mm:ss.xx] times scroll with the song on iPhone." : "Paste plain text or an .lrc file with [mm:ss.xx] times.")
                .font(PrettifyFont.text(12, weight: .medium))
                .foregroundStyle(MacPalette.subtle)
            if lyricsLoaded {
                MacTextArea(text: $lyrics.value, prompt: "[00:12.30] First line", height: 240, monospaced: true)
            } else {
                RoundedRectangle(cornerRadius: 6).fill(MacPalette.field).frame(height: 240)
            }
            HStack(spacing: 8) {
                Button("Import .lrc") {
                    if let text = model.chooseLyricsFile() { lyrics.value = text }
                }
                .buttonStyle(MacPillButtonStyle())
                Button("Clear") { lyrics.value = "" }
                    .buttonStyle(MacPillButtonStyle())
                    .disabled(lyrics.value.isEmpty)
            }
        } bar: {
            MacSaveBar(
                isDirty: isDirty,
                canSave: draft.value.title.prettifyNilIfEmpty != nil && !parsedArtists.isEmpty,
                savedAt: draft.savedAt ?? lyrics.savedAt,
                discard: {
                    draft.discard()
                    artists.discard()
                    lyrics.discard()
                },
                save: save
            )
        }
        .task(id: source.id) {
            let payload = model.lyrics(for: source.id)
            let text = payload.synced.isEmpty ? (payload.plain ?? "") : SyncedLyricsParser.render(payload.synced)
            lyrics = MacDraft(text)
            lyricsLoaded = true
        }
        .onChange(of: source) { _, latest in
            draft.receive(latest, fields: Self.fields)
            artists.receive(latest.artistNames.joined(separator: ", "), fields: [])
        }
        .onChange(of: isDirty, initial: true) { _, dirty in router.editorIsDirty = dirty }
    }

    private func info(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(PrettifyFont.text(12, weight: .bold)).foregroundStyle(MacPalette.subtle)
            Text(value).font(PrettifyFont.text(14, weight: .medium))
        }
    }

    private func save() {
        // Lyrics first: the track save republishes the library and must already see them.
        if lyrics.isDirty {
            lyrics.markSaving()
            model.updateLyrics(trackID: source.id, source: lyrics.value)
            lyrics.receive(lyrics.value, fields: [])
            // The lyric flags were just recomputed; don't write the old ones back.
            if let latest = model.index.tracks[source.id] {
                draft.value.hasLyrics = latest.hasLyrics
                draft.value.hasSyncedLyrics = latest.hasSyncedLyrics
            }
        }
        if draft.isDirty || artists.isDirty {
            draft.value.artistNames = parsedArtists
            draft.markSaving()
            artists.markSaving()
            model.updateTrack(draft.value)
        }
    }
}

// MARK: - Artist

private struct MacArtistEditor: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let source: MusicArtist
    @State private var draft: MacDraft<MusicArtist>
    @State private var saveError: String?

    init(source: MusicArtist) {
        self.source = source
        _draft = State(initialValue: MacDraft(Self.prepared(source)))
    }

    private static let fields: [MacDraftField<MusicArtist>] = [
        .init(\.name), .init(\.sortName), .init(\.albumIDs), .init(\.biography), .init(\.artworkRevision),
        .init(\.aboutArtworkRevision), .init(\.isVerifiedByPrettify), .init(\.monthlyListeners), .init(\.worldRank),
        .init(\.profileDetails), .init(\.artistDetails), .init(\.facebookURL), .init(\.instagramURL), .init(\.xURL)
    ]

    /// Older libraries kept artist facts as a loose list; the editor works on the fixed rows.
    private static func prepared(_ artist: MusicArtist) -> MusicArtist {
        var value = artist
        if value.artistDetails == nil, value.profileDetails != nil {
            value.artistDetails = ArtistProfileDetails(legacy: value.profileDetails)
        }
        return value
    }

    private var duplicates: [MusicArtist] {
        model.library.catalog.artists.filter {
            $0.id != source.id && $0.name.prettifyArtistMatchKey == draft.value.name.prettifyArtistMatchKey
        }
    }

    var body: some View {
        let photo = model.artistArtwork(artistID: source.id)
        let aboutPhoto = model.artistAboutArtwork(artistID: source.id)

        MacEditorScroll {
            MacField("Artist photo") {
                MacEditableCover(onChoose: { choose(about: false) }, onDrop: { model.setArtistArtwork($0, artistID: source.id) }) {
                    MacArtistArtwork(artist: source, circular: false, maxPixelSize: 900)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                HStack(spacing: 8) {
                    Button(photo == nil ? "Add photo" : "Change photo") { choose(about: false) }
                        .buttonStyle(MacPillButtonStyle())
                    Button("Remove") { model.setArtistArtwork(nil, artistID: source.id) }
                        .buttonStyle(MacPillButtonStyle())
                        .disabled(photo == nil)
                }
            }
            MacField("About photo") {
                HStack(spacing: 12) {
                    MacEditableCover(onChoose: { choose(about: true) }, onDrop: { model.setArtistAboutArtwork($0, artistID: source.id) }) {
                        MacDataArtwork(data: aboutPhoto, cacheKey: "about-\(source.id)-\(source.aboutArtworkRevision ?? 0)",
                                       symbol: "photo", cornerRadius: 0, maxPixelSize: 600)
                    }
                    .frame(width: 150, height: 100)
                    VStack(alignment: .leading, spacing: 8) {
                        Button(aboutPhoto == nil ? "Add photo" : "Change") { choose(about: true) }
                            .buttonStyle(MacPillButtonStyle())
                        Button("Remove") { model.setArtistAboutArtwork(nil, artistID: source.id) }
                            .buttonStyle(MacPillButtonStyle())
                            .disabled(aboutPhoto == nil)
                    }
                }
            }

            MacField("Name") { TextField("", text: $draft.value.name, prompt: macPrompt("Artist name")).macInput() }
            MacField("Sort as") { TextField("", text: $draft.value.sortName, prompt: macPrompt("Name used for sorting")).macInput() }
            Toggle(isOn: Binding(get: { draft.value.isVerifiedByPrettify ?? true }, set: { draft.value.isVerifiedByPrettify = $0 })) {
                Text("Verified badge").font(PrettifyFont.text(14, weight: .medium))
            }
            .toggleStyle(.switch)
            .tint(PrettifyTheme.accent)
            HStack(spacing: 12) {
                MacField("Monthly listeners") {
                    TextField("", value: $draft.value.monthlyListeners, format: .number, prompt: macPrompt("Optional")).macInput()
                }
                MacField("World rank") {
                    TextField("", value: $draft.value.worldRank, format: .number, prompt: macPrompt("Optional")).macInput()
                }
                .frame(width: 110)
            }
            MacField("Biography") {
                MacTextArea(text: $draft.value.biography.orEmpty, prompt: "Shown in the About card", height: 130)
            }

            MacSectionTitle(title: "Artist facts")
            Text("Each fact is its own row on the iPhone artist page. Empty ones are hidden.")
                .font(PrettifyFont.text(12, weight: .medium))
                .foregroundStyle(MacPalette.subtle)
            ForEach(ArtistDetailKind.allCases) { kind in
                HStack(alignment: .top, spacing: 10) {
                    ArtistDetailSymbol(kind: kind, size: 18)
                        .frame(width: 24, height: 24)
                        .padding(.top, 22)
                    MacField(kind.title) {
                        MacTextArea(text: fact(kind), prompt: kind.prompt, height: 54)
                    }
                }
            }

            MacSectionTitle(title: "Links")
            MacField("Instagram") { TextField("", text: $draft.value.instagramURL.orEmpty, prompt: macPrompt("https://instagram.com/…")).macInput() }
            MacField("X") { TextField("", text: $draft.value.xURL.orEmpty, prompt: macPrompt("https://x.com/…")).macInput() }
            MacField("Facebook") { TextField("", text: $draft.value.facebookURL.orEmpty, prompt: macPrompt("https://facebook.com/…")).macInput() }

            if !duplicates.isEmpty {
                MacSectionTitle(title: "Possible duplicates")
                ForEach(duplicates) { candidate in
                    Button("Merge \(candidate.name) into this artist") { model.mergeArtist(candidate.id, into: source.id) }
                        .buttonStyle(MacPillButtonStyle())
                }
            }
        } bar: {
            MacSaveBar(
                isDirty: draft.isDirty,
                canSave: draft.value.name.prettifyNilIfEmpty != nil,
                savedAt: draft.savedAt,
                error: saveError,
                discard: {
                    draft.discard()
                    saveError = nil
                },
                save: save
            )
        }
        .onChange(of: source) { _, latest in draft.receive(Self.prepared(latest), fields: Self.fields) }
        .onChange(of: draft.isDirty, initial: true) { _, dirty in router.editorIsDirty = dirty }
        .onChange(of: draft.value) { _, _ in saveError = nil }
    }

    private func fact(_ kind: ArtistDetailKind) -> Binding<String> {
        Binding(
            get: { draft.value.artistDetails?.text(for: kind) ?? "" },
            set: { text in
                var details = draft.value.artistDetails ?? ArtistProfileDetails()
                details.setText(text, for: kind)
                draft.value.artistDetails = details
            }
        )
    }

    private func choose(about: Bool) {
        guard let data = model.chooseImage() else { return }
        if about {
            model.setArtistAboutArtwork(data, artistID: source.id)
        } else {
            model.setArtistArtwork(data, artistID: source.id)
        }
    }

    private func save() {
        var value = draft.value
        value.biography = value.biography?.prettifyNilIfEmpty
        value.facebookURL = value.facebookURL?.prettifyNilIfEmpty
        value.instagramURL = value.instagramURL?.prettifyNilIfEmpty
        value.xURL = value.xURL?.prettifyNilIfEmpty
        value.artistDetails = value.artistDetails?.normalized() ?? ArtistProfileDetails()
        draft.value = value
        draft.markSaving()
        if !model.updateArtist(value) {
            saveError = model.lastError ?? "Could not save artist changes."
        }
    }
}

// MARK: - Playlist

private struct MacPlaylistEditor: View {
    @EnvironmentObject private var model: MacLibraryModel
    @EnvironmentObject private var router: MacRouter
    let source: MusicPlaylist
    @State private var draft: MacDraft<MusicPlaylist>

    init(source: MusicPlaylist) {
        self.source = source
        _draft = State(initialValue: MacDraft(source))
    }

    private static let fields: [MacDraftField<MusicPlaylist>] = [
        .init(\.name), .init(\.trackIDs), .init(\.isPinned), .init(\.isDownloaded), .init(\.createdAt), .init(\.updatedAt),
        .init(\.artworkData), .init(\.headerColorHex), .init(\.trackAddedAt), .init(\.sortOrder)
    ]

    var body: some View {
        MacEditorScroll {
            HStack(alignment: .top, spacing: 14) {
                MacEditableCover(onChoose: chooseCover, onDrop: { draft.value.artworkData = MacImageDecoding.squareJPEG($0) ?? $0 }) {
                    MacPlaylistArtwork(playlist: draft.value, cornerRadius: 0, maxPixelSize: 400)
                }
                .frame(width: 140, height: 140)
                .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 8) {
                    Button("Change cover", action: chooseCover)
                        .buttonStyle(MacPillButtonStyle())
                    Button("Use song covers") { draft.value.artworkData = nil }
                        .buttonStyle(MacPillButtonStyle())
                        .disabled(draft.value.artworkData == nil)
                }
            }
            MacField("Name") { TextField("", text: $draft.value.name, prompt: macPrompt("Add a name")).macInput() }
            Toggle(isOn: $draft.value.isPinned) { Text("Pin to the top of Your Library").font(PrettifyFont.text(14, weight: .medium)) }
                .toggleStyle(.switch)
                .tint(PrettifyTheme.accent)
            Toggle(isOn: $draft.value.isDownloaded) { Text("Download on iPhone").font(PrettifyFont.text(14, weight: .medium)) }
                .toggleStyle(.switch)
                .tint(PrettifyTheme.accent)
            MacField("Sort songs by") {
                Picker("", selection: Binding(get: { draft.value.sortOrder ?? .custom }, set: { draft.value.sortOrder = $0 })) {
                    ForEach(MusicPlaylistSort.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
            }
            MacField("Songs · drag to reorder, ⌫ to remove") {
                List {
                    ForEach(draft.value.trackIDs, id: \.self) { id in
                        HStack(spacing: 10) {
                            Image(systemName: "line.3.horizontal").foregroundStyle(MacPalette.subtle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.index.tracks[id]?.title ?? "Missing song").lineLimit(1)
                                Text(model.index.tracks[id]?.artistNames.joined(separator: ", ") ?? "")
                                    .font(PrettifyFont.text(12, weight: .medium))
                                    .foregroundStyle(MacPalette.subtle)
                                    .lineLimit(1)
                            }
                        }
                        .font(PrettifyFont.text(14, weight: .medium))
                    }
                    .onMove { from, to in
                        draft.value.trackIDs.move(fromOffsets: from, toOffset: to)
                        draft.value.sortOrder = .custom
                    }
                    .onDelete { offsets in
                        let removed = Set(offsets.map { draft.value.trackIDs[$0] })
                        draft.value.trackIDs.remove(atOffsets: offsets)
                        draft.value.trackAddedAt = draft.value.trackAddedAt?.filter { !removed.contains($0.key) }
                    }
                }
                .scrollContentBackground(.hidden)
                .frame(height: min(CGFloat(max(draft.value.trackIDs.count, 3)) * 40 + 12, 360))
                .background(RoundedRectangle(cornerRadius: 6).fill(MacPalette.field))
            }
            Text("Add songs from the playlist page, or from any song's ⋯ menu.")
                .font(PrettifyFont.text(12, weight: .medium))
                .foregroundStyle(MacPalette.subtle)
        } bar: {
            MacSaveBar(
                isDirty: draft.isDirty,
                canSave: draft.value.name.prettifyNilIfEmpty != nil,
                savedAt: draft.savedAt,
                discard: { draft.discard() },
                save: save
            )
        }
        .onChange(of: source) { _, latest in draft.receive(latest, fields: Self.fields) }
        .onChange(of: draft.isDirty, initial: true) { _, dirty in router.editorIsDirty = dirty }
    }

    private func chooseCover() {
        if let data = model.choosePlaylistCover() { draft.value.artworkData = data }
    }

    private func save() {
        draft.markSaving()
        model.updatePlaylist(draft.value)
    }
}
