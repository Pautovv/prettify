import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Spotify-style Settings page. Library numbers, diagnostics and maintenance live here,
/// out of the way of browsing.
struct MacSettingsPage: View {
    @EnvironmentObject private var model: MacLibraryModel
    @ObservedObject var server: LibraryServer
    @State private var showingStories = false

    private var catalog: MusicCatalog { model.library.catalog }

    var body: some View {
        MacPageScaffold(title: "Settings", dockAfter: 30) {
            VStack(alignment: .leading, spacing: 40) {
                Text("Settings")
                    .prettifyTitle(32)

                section("Music library") {
                    row("Music folder", detail: model.rootURL.path, monospaced: true) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.rootURL]) }
                            .buttonStyle(MacPillButtonStyle())
                        Button("Change folder") { model.chooseMusicFolder() }
                            .buttonStyle(MacPillButtonStyle())
                    }
                    row("Rescan", detail: model.isScanning ? "Reading your music folder…" : "prettify watches the folder and picks up new files on its own.") {
                        Button(model.isScanning ? "Scanning…" : "Rescan now") { model.rescan() }
                            .buttonStyle(MacPillButtonStyle())
                            .disabled(model.isScanning)
                    }
                }

                section("Your library") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        stat(catalog.tracks.count.formatted(), "songs")
                        stat(catalog.albums.count.formatted(), "releases")
                        stat(catalog.artists.count.formatted(), "artists")
                        stat(server.userState.playlists.count.formatted(), "playlists")
                        stat(MacFormat.collectionDuration(catalog.tracks.reduce(0) { $0 + $1.duration }), "of music")
                        stat(ByteCountFormatter.string(fromByteCount: catalog.tracks.reduce(0) { $0 + ($1.fileSize ?? 0) }, countStyle: .file), "on disk")
                        stat(catalog.tracks.filter(\.hasSyncedLyrics).count.formatted(), "with synced lyrics")
                        stat(server.userState.likedTrackIDs.count.formatted(), "liked on iPhone")
                    }
                    .padding(.vertical, 8)
                }

                section("iPhone") {
                    row("Connection", detail: ServerStatusLabel.label(for: server.status)) {
                        Circle().fill(ServerStatusLabel.color(for: server.status)).frame(width: 10, height: 10)
                    }
                    row("Profile", detail: "\(server.userState.profile.nickname) · edit the name and photo on your iPhone") {
                        MacProfileAvatar(profile: server.userState.profile).frame(width: 32, height: 32)
                    }
                    row("Search stories", detail: "\(catalog.discoveryStories?.count ?? 0) cards at the top of Search on iPhone") {
                        Button("Edit stories") { showingStories = true }
                            .buttonStyle(MacPillButtonStyle())
                    }
                }

                section("Edits") {
                    row("Undo last edit", detail: model.editBackupCount == 0 ? "Nothing to undo yet." : "\(model.editBackupCount) saved points to go back to.") {
                        Button("Undo") { model.undoLastEdit() }
                            .buttonStyle(MacPillButtonStyle())
                            .disabled(model.editBackupCount == 0)
                    }
                    row("Back up edits", detail: "Keeps a copy of every name, cover and lyric change. Audio files are never modified.") {
                        Button("Back up now") { model.createEditsBackup() }
                            .buttonStyle(MacPillButtonStyle())
                    }
                }

                section("Diagnostics") {
                    if model.library.issues.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(PrettifyTheme.accent)
                            Text("The last scan read every audio file without problems.")
                                .foregroundStyle(MacPalette.subtle)
                        }
                        .padding(.vertical, 8)
                    } else {
                        Text("\(model.library.issues.count) files could not be read")
                            .font(PrettifyFont.text(14, weight: .bold))
                        ForEach(model.library.issues) { issue in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(issue.message).font(PrettifyFont.text(14, weight: .medium))
                                Text(issue.path)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(MacPalette.subtle)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }

                section("About") {
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
                    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
                    row("prettify for Mac", detail: "Version \(version) (\(build))") { EmptyView() }
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 28)
            .frame(maxWidth: 920, alignment: .leading)
        }
        .sheet(isPresented: $showingStories) {
            MacDiscoveryStoriesEditor()
                .environmentObject(model)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(PrettifyFont.text(16, weight: .bold))
                .padding(.bottom, 8)
            content()
        }
    }

    private func row<Accessory: View>(_ title: String, detail: String, monospaced: Bool = false, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(PrettifyFont.text(14, weight: .medium))
                Text(detail)
                    .font(monospaced ? .system(size: 12, design: .monospaced) : PrettifyFont.text(13, weight: .regular))
                    .foregroundStyle(MacPalette.subtle)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 12)
            accessory()
        }
        .padding(.vertical, 10)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(PrettifyFont.text(22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(PrettifyFont.text(13, weight: .medium)).foregroundStyle(MacPalette.subtle)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

/// The cards at the top of Search on iPhone: a cover, a title and an optional album to open.
struct MacDiscoveryStoriesEditor: View {
    @EnvironmentObject private var model: MacLibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var stories: [DiscoveryStory] = []
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Search stories").prettifyTitle(28)
                    Text("Up to 8 cards. They drift gently on the iPhone Search page.")
                        .foregroundStyle(MacPalette.subtle)
                }
                Spacer()
                Button("Add story") {
                    stories.append(DiscoveryStory(title: "New story"))
                    saved = false
                }
                .buttonStyle(MacPillButtonStyle())
                .disabled(stories.count >= 8)
            }

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(stories.indices, id: \.self) { index in
                        HStack(alignment: .top, spacing: 14) {
                            MacEditableCover(onChoose: { chooseImage(for: index) }, onDrop: { setImage($0, at: index) }) {
                                MacDataArtwork(data: stories[index].imageData,
                                               cacheKey: "story-\(stories[index].id)-\(stories[index].imageData.map(MacImageDecoding.fingerprint) ?? "")",
                                               symbol: "photo", cornerRadius: 0, maxPixelSize: 400)
                            }
                            .frame(width: 90, height: 124)
                            VStack(alignment: .leading, spacing: 10) {
                                TextField("Title", text: $stories[index].title)
                                    .textFieldStyle(.roundedBorder)
                                Picker("Opens", selection: $stories[index].albumID) {
                                    Text("Nothing").tag(nil as String?)
                                    ForEach(model.index.recentlyAdded) { album in
                                        Text("\(album.title) — \(album.artistName)").tag(Optional(album.id))
                                    }
                                }
                                HStack {
                                    Button("Choose image") { chooseImage(for: index) }
                                    if stories[index].imageData != nil {
                                        Button("Remove image") { stories[index].imageData = nil }
                                    }
                                    Spacer()
                                    Button(role: .destructive) { stories.remove(at: index) } label: { Image(systemName: "trash") }
                                }
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                    }
                }
            }

            HStack {
                Text(saved ? "Saved — the iPhone picks them up on its next sync" : "Images are resized for fast loading")
                    .foregroundStyle(MacPalette.subtle)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(MacPillButtonStyle())
                Button("Save stories") {
                    model.setDiscoveryStories(stories.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                    saved = true
                }
                .buttonStyle(MacPillButtonStyle(prominent: true))
            }
        }
        .padding(24)
        .frame(minWidth: 720, minHeight: 560)
        .background(MacPalette.raised)
        .onAppear { stories = model.library.catalog.discoveryStories ?? [] }
        .onChange(of: stories) { _, _ in saved = false }
    }

    private func chooseImage(for index: Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        setImage(data, at: index)
    }

    private func setImage(_ data: Data, at index: Int) {
        guard stories.indices.contains(index),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 900
              ] as CFDictionary),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.78]) else { return }
        stories[index].imageData = jpeg
    }
}
