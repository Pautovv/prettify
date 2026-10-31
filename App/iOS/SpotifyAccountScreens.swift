import SwiftUI
import UIKit

// MARK: - Shared chrome

/// The circular back button and centred title Spotify uses on its own pages.
struct SpotifyPageHeader<Trailing: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(PrettifyFont.text(17, weight: .bold))
                .lineLimit(1)
                .padding(.horizontal, 60)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 42, height: 42)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer()
                trailing()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 56)
    }
}

extension SpotifyPageHeader where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// A dark page with Spotify's header, used by Settings and the sidebar pages.
struct SpotifyPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            SpotifyPageHeader(title: title)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content()
                }
                .padding(.bottom, 24)
            }
        }
        .background(Color(red: 0.07, green: 0.07, blue: 0.07).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Icon, bold title, grey summary, chevron — Spotify's settings row.
struct SpotifySettingsRow: View {
    let symbol: String
    let title: String
    var subtitle: String?
    var showsChevron = true
    var tint: Color = .white

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(PrettifyFont.text(17, weight: .bold))
                    .foregroundStyle(tint)
                if let subtitle {
                    Text(subtitle)
                        .font(PrettifyFont.text(14, weight: .medium))
                        .foregroundStyle(PrettifyTheme.subtle)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PrettifyTheme.subtle)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 72)
        .contentShape(Rectangle())
    }
}

private struct SpotifySectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .prettifyTitle(20)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.top, 26)
            .padding(.bottom, 8)
    }
}

/// Title and value or control on one line, for settings sub-pages.
private struct SpotifyValueRow<Accessory: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(PrettifyFont.text(16, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(PrettifyFont.text(13, weight: .medium))
                        .foregroundStyle(PrettifyTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            accessory()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
    }
}

// MARK: - Sidebar

struct SpotifyAccountSidebar: View {
    @EnvironmentObject private var model: PhoneAppModel
    let open: (SpotifyRoute) -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    Button { open(.profile) } label: {
                        HStack(spacing: 14) {
                            SpotifyProfileAvatar(profile: model.userState.profile, size: 54)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.userState.profile.nickname)
                                    .prettifyTitle(20)
                                    .lineLimit(1)
                                Text("View profile")
                                    .font(PrettifyFont.text(14, weight: .medium))
                                    .foregroundStyle(PrettifyTheme.subtle)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sidebar.profile")

                    Divider().overlay(Color.white.opacity(0.08))

                    Button { open(.settingsPage(.sync)) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "laptopcomputer")
                                .font(.system(size: 17, weight: .medium))
                                .frame(width: 40, height: 40)
                                .background(Color.white.opacity(0.1), in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your Mac")
                                    .font(PrettifyFont.text(16, weight: .bold))
                                ConnectionPill(state: model.connectionState)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.bottom, 16)

                row("Listening stats", symbol: "chart.line.uptrend.xyaxis", route: .stats)
                row("Recents", symbol: "clock.arrow.circlepath", route: .recents)
                row("Downloads", symbol: "arrow.down.circle", route: .browse(.downloaded))
                row("Equalizer", symbol: "slider.vertical.3", route: .settingsPage(.playback))
                row("Settings and privacy", symbol: "gearshape", route: .settings)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.11, green: 0.11, blue: 0.11).ignoresSafeArea())
        .foregroundStyle(.white)
        .accessibilityIdentifier("sidebar")
    }

    private func row(_ title: String, symbol: String, route: SpotifyRoute) -> some View {
        Button { open(route) } label: {
            HStack(spacing: 18) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .regular))
                    .frame(width: 30)
                Text(title)
                    .font(PrettifyFont.text(17, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 6)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Settings

enum SpotifySettingsPage: String, Hashable, CaseIterable {
    case appearance, playback, offline, sync, health, about

    var title: String {
        switch self {
        case .appearance: return "Content and display"
        case .playback: return "Playback"
        case .offline: return "Data-saving and offline"
        case .sync: return "Your Mac"
        case .health: return "Library health"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: return "paintpalette"
        case .playback: return "speaker.wave.2"
        case .offline: return "arrow.down.circle"
        case .sync: return "laptopcomputer.and.iphone"
        case .health: return "stethoscope"
        case .about: return "info.circle"
        }
    }
}

struct SpotifySettingsScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @State private var editingProfile = false

    var body: some View {
        SpotifyPage(title: "Settings") {
            HStack(spacing: 10) {
                NavigationLink(value: SpotifyRoute.settingsPage(.offline)) {
                    tile(symbol: "arrow.down.circle", title: "Offline",
                         subtitle: "\(model.downloadedTrackIDs.count) songs • \(model.downloadedStorageDescription)")
                }
                NavigationLink(value: SpotifyRoute.settingsPage(.sync)) {
                    tile(symbol: "laptopcomputer", title: "Your Mac", subtitle: connectionSummary)
                }
            }
            .buttonStyle(SpotifyPressableCardStyle())
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 10)

            Button { editingProfile = true } label: {
                SpotifySettingsRow(symbol: "person.crop.circle", title: "Account",
                                   subtitle: "\(model.userState.profile.nickname) • Photo • Bio")
            }
            .buttonStyle(.plain)

            ForEach(SpotifySettingsPage.allCases, id: \.self) { page in
                NavigationLink(value: SpotifyRoute.settingsPage(page)) {
                    SpotifySettingsRow(symbol: page.symbol, title: page.title, subtitle: summary(for: page))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.\(page.rawValue)")
            }
        }
        .sheet(isPresented: $editingProfile) { SpotifyProfileEditor() }
        .onAppear { model.refreshStorageUsage() }
    }

    private var connectionSummary: String {
        switch model.connectionState {
        case .online: return "Connected"
        case .syncing: return "Syncing…"
        case .searching: return "Looking for it…"
        case .offline: return "Offline"
        case .failed: return "Can't connect"
        }
    }

    private func summary(for page: SpotifySettingsPage) -> String {
        switch page {
        case .appearance: return "Accent color • Background • Home shelves"
        case .playback: return "Equalizer • \(model.player.outputProfile.displayName)"
        case .offline: return "Downloads • Playback cache"
        case .sync: return model.lastSyncDate.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? connectionSummary
        case .health: return model.libraryIssues.isEmpty ? "No problems found" : "\(model.libraryIssues.count) files need attention"
        case .about: return "Version \(Self.version) • Licenses"
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private func tile(symbol: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .frame(height: 28)
            Text(title)
                .font(PrettifyFont.text(15, weight: .bold))
            Text(subtitle)
                .font(PrettifyFont.text(13, weight: .medium))
                .foregroundStyle(PrettifyTheme.subtle)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal, 8)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct SpotifySettingsPageScreen: View {
    let page: SpotifySettingsPage

    var body: some View {
        switch page {
        case .appearance: SpotifyAppearanceSettingsScreen()
        case .playback: SpotifyPlaybackSettingsScreen()
        case .offline: SpotifyOfflineSettingsScreen()
        case .sync: SpotifySyncSettingsScreen()
        case .health: SpotifyDiagnosticsScreen()
        case .about: SpotifyAboutScreen()
        }
    }
}

private struct SpotifyPlaybackSettingsScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @State private var showingEQ = false

    var body: some View {
        SpotifyPlaybackSettingsContent(player: model.player, showingEQ: $showingEQ)
            .sheet(isPresented: $showingEQ) { EqualizerView(player: model.player) }
    }
}

private struct SpotifyPlaybackSettingsContent: View {
    @ObservedObject var player: AudioPlayer
    @Binding var showingEQ: Bool

    var body: some View {
        SpotifyPage(title: "Playback") {
            SpotifySectionTitle(text: "Equalizer")
            SpotifyValueRow(title: "Equalizer",
                            subtitle: "Tune the sound. Headphones and speakers keep separate settings.") {
                Toggle("", isOn: $player.isEQEnabled)
                    .labelsHidden()
                    .tint(PrettifyTheme.accent)
            }
            Button { showingEQ = true } label: {
                SpotifySettingsRow(symbol: "slider.vertical.3", title: "Adjust equalizer",
                                   subtitle: "Now editing: \(player.outputProfile.displayName)")
            }
            .buttonStyle(.plain)

            SpotifySectionTitle(text: "Output")
            SpotifyValueRow(title: "Playing on", subtitle: player.outputDeviceName) {
                Image(systemName: player.outputProfile == .headphones ? "headphones" : "hifispeaker")
                    .font(.system(size: 20))
                    .foregroundStyle(PrettifyTheme.accent)
            }
        }
    }
}

private struct SpotifyOfflineSettingsScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @State private var confirmingDelete = false

    var body: some View {
        SpotifyPage(title: "Data-saving and offline") {
            SpotifySectionTitle(text: "Downloads")
            SpotifyValueRow(title: "Downloaded songs") { valueText("\(model.downloadedTrackIDs.count)") }
            SpotifyValueRow(title: "Storage used", subtitle: "Songs kept on this iPhone for listening without your Mac") {
                valueText(model.downloadedStorageDescription)
            }
            NavigationLink(value: SpotifyRoute.browse(.downloaded)) {
                SpotifySettingsRow(symbol: "music.note.list", title: "See downloaded songs")
            }
            .buttonStyle(.plain)

            SpotifySectionTitle(text: "Cache")
            SpotifyValueRow(title: "Temporary playback cache",
                            subtitle: "Streamed songs are kept briefly and cleared automatically") {
                valueText(model.streamCacheStorageDescription)
            }

            if !model.downloadedTrackIDs.isEmpty {
                Button { confirmingDelete = true } label: {
                    Text("Remove all downloads")
                        .font(PrettifyFont.text(15, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .frame(height: 44)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.5)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 22)
            }
        }
        .confirmationDialog("Remove all downloaded songs?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { model.deleteAllDownloads() }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { model.refreshStorageUsage() }
    }

    private func valueText(_ text: String) -> some View {
        Text(text)
            .font(PrettifyFont.text(15, weight: .semibold))
            .foregroundStyle(PrettifyTheme.subtle)
    }
}

private struct SpotifySyncSettingsScreen: View {
    @EnvironmentObject private var model: PhoneAppModel

    var body: some View {
        SpotifyPage(title: "Your Mac") {
            VStack(spacing: 14) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(PrettifyTheme.accent)
                ConnectionPill(state: model.connectionState)
                    .scaleEffect(1.15)
                Text("prettify on your Mac shares your music over Wi-Fi. Songs you've downloaded play without it.")
                    .font(PrettifyFont.text(14, weight: .medium))
                    .foregroundStyle(PrettifyTheme.subtle)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)

            if let lastSyncDate = model.lastSyncDate {
                SpotifyValueRow(title: "Last updated") {
                    Text(lastSyncDate.formatted(date: .abbreviated, time: .shortened))
                        .font(PrettifyFont.text(15, weight: .semibold))
                        .foregroundStyle(PrettifyTheme.subtle)
                }
            }
            SpotifyValueRow(title: "Library") {
                Text("\(model.catalog.tracks.count) songs")
                    .font(PrettifyFont.text(15, weight: .semibold))
                    .foregroundStyle(PrettifyTheme.subtle)
            }

            Button { model.retryConnection() } label: {
                Text("Reconnect")
                    .font(PrettifyFont.text(15, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 28)
                    .frame(height: 46)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(SpotifyPressableCardStyle())
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        }
    }
}

struct SpotifyDiagnosticsScreen: View {
    @EnvironmentObject private var model: PhoneAppModel
    @State private var audioEvents = AudioEventLog.shared.recentLines()

    var body: some View {
        SpotifyPage(title: "Library health") {
            SpotifySectionTitle(text: "Catalog")
            countRow("Artists", model.catalog.artists.count)
            countRow("Albums & singles", model.catalog.albums.count)
            countRow("Songs", model.catalog.tracks.count)
            countRow("Downloaded", model.downloadedTrackIDs.count)

            SpotifySectionTitle(text: "File scan")
            if model.libraryIssues.isEmpty {
                Label("No damaged or unreadable files found", systemImage: "checkmark.circle.fill")
                    .font(PrettifyFont.text(15, weight: .semibold))
                    .foregroundStyle(PrettifyTheme.accent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            } else {
                ForEach(model.libraryIssues) { issue in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(issue.message)
                            .font(PrettifyFont.text(15, weight: .semibold))
                        Text(issue.path)
                            .font(PrettifyFont.text(12, weight: .medium))
                            .foregroundStyle(PrettifyTheme.subtle)
                            .textSelection(.enabled)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }

            SpotifySectionTitle(text: "Audio events")
            Text("If you hear a glitch, share this log — it shows what the audio hardware was doing.")
                .font(PrettifyFont.text(13, weight: .medium))
                .foregroundStyle(PrettifyTheme.subtle)
                .padding(.horizontal, 16)
            if audioEvents.isEmpty {
                Text("Nothing unusual recorded.")
                    .font(PrettifyFont.text(14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            } else {
                ShareLink(item: AudioEventLog.shared.fileURL) {
                    Label("Share audio log", systemImage: "square.and.arrow.up")
                        .font(PrettifyFont.text(14, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 38)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.5)))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                ForEach(Array(audioEvents.prefix(30).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(3)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 3)
                }
            }

            if !model.downloadFailuresByTrackID.isEmpty {
                SpotifySectionTitle(text: "Downloads to retry")
                ForEach(model.downloadFailuresByTrackID.keys.sorted(), id: \.self) { id in
                    if let track = model.track(id: id) {
                        SpotifyValueRow(title: track.title,
                                        subtitle: model.downloadFailuresByTrackID[id] ?? "Download interrupted") {
                            Button("Retry") { Task { try? await model.download(track, manual: false) } }
                                .font(PrettifyFont.text(14, weight: .bold))
                                .foregroundStyle(PrettifyTheme.accent)
                        }
                    }
                }
            }
        }
    }

    private func countRow(_ title: String, _ value: Int) -> some View {
        SpotifyValueRow(title: title) {
            Text("\(value)")
                .font(PrettifyFont.text(15, weight: .semibold))
                .foregroundStyle(PrettifyTheme.subtle)
        }
    }
}

private struct SpotifyAboutScreen: View {
    var body: some View {
        SpotifyPage(title: "About") {
            VStack(spacing: 12) {
                PrettifyBrandMark()
                    .frame(width: 64, height: 64)
                Text("prettify")
                    .prettifyTitle(26)
                Text("Version \(SpotifySettingsScreen.version)")
                    .font(PrettifyFont.text(14, weight: .medium))
                    .foregroundStyle(PrettifyTheme.subtle)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)

            SpotifySectionTitle(text: "Licenses")
            SpotifyValueRow(title: "Figtree",
                            subtitle: "Typeface by Erik Kennedy, SIL Open Font License 1.1") { EmptyView() }
        }
    }
}

struct SpotifyAppearanceSettingsScreen: View {
    @AppStorage("prettify.profileGradient") private var profileGradient = "Graphite"
    @AppStorage(AppearanceKeys.accent) private var accent = PrettifyAccentOption.spotify.rawValue
    @AppStorage(AppearanceKeys.surface) private var surface = PrettifySurfaceOption.pureBlack.rawValue
    @AppStorage(AppearanceKeys.dynamicPlayerBackground) private var dynamicPlayerBackground = true
    @AppStorage(AppearanceKeys.artworkCornerRadius) private var artworkCornerRadius = 6.0
    @AppStorage(AppearanceKeys.libraryLayout) private var libraryLayout = PrettifyLibraryLayout.grid.rawValue
    @AppStorage(AppearanceKeys.compactTrackRows) private var compactTrackRows = false
    @AppStorage(AppearanceKeys.homeRecent) private var homeRecent = true
    @AppStorage(AppearanceKeys.homeArtists) private var homeArtists = true
    @AppStorage(AppearanceKeys.homeJumpBackIn) private var homeJumpBackIn = true
    @AppStorage(AppearanceKeys.homePlaylists) private var homePlaylists = true
    @AppStorage(AppearanceKeys.homeMoreLike) private var homeMoreLike = true
    @AppStorage(AppearanceKeys.homeLibrary) private var homeLibrary = true

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        SpotifyPage(title: "Content and display") {
            SpotifySectionTitle(text: "Accent color")
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(PrettifyAccentOption.allCases) { option in
                    Button { accent = option.rawValue } label: {
                        VStack(spacing: 8) {
                            ZStack {
                                Circle().fill(option.color).frame(width: 44, height: 44)
                                if accent == option.rawValue {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(.black)
                                }
                            }
                            Text(option.rawValue)
                                .font(PrettifyFont.text(12, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            SpotifySectionTitle(text: "Background")
            choice(PrettifySurfaceOption.allCases.map(\.rawValue), selection: $surface)

            SpotifySectionTitle(text: "Now Playing")
            toggleRow("Use artwork colors", subtitle: "Tint the player with the cover's colors", isOn: $dynamicPlayerBackground)
            SpotifyValueRow(title: "Artwork corners", subtitle: "\(Int(artworkCornerRadius)) pt") { EmptyView() }
            Slider(value: $artworkCornerRadius, in: 0...24, step: 1)
                .tint(PrettifyTheme.accent)
                .padding(.horizontal, 16)

            SpotifySectionTitle(text: "Your Library")
            choice(PrettifyLibraryLayout.allCases.map(\.rawValue), selection: $libraryLayout)
            toggleRow("Compact song rows", subtitle: "Fit more songs on screen", isOn: $compactTrackRows)

            SpotifySectionTitle(text: "Profile")
            choice(SpotifyProfileGradient.options, selection: $profileGradient)

            SpotifySectionTitle(text: "Home shelves")
            Text("The grid at the top of Home always shows what you played last.")
                .font(PrettifyFont.text(13, weight: .medium))
                .foregroundStyle(PrettifyTheme.subtle)
                .padding(.horizontal, 16)
            toggleRow("Recently played", isOn: $homeRecent)
            toggleRow("Your top artists", isOn: $homeArtists)
            toggleRow("Jump back in", isOn: $homeJumpBackIn)
            toggleRow("Your playlists", isOn: $homePlaylists)
            toggleRow("More like an artist", isOn: $homeMoreLike)
            toggleRow("From your library", isOn: $homeLibrary)

            Button {
                accent = PrettifyAccentOption.spotify.rawValue
                surface = PrettifySurfaceOption.pureBlack.rawValue
                dynamicPlayerBackground = true
                artworkCornerRadius = 6
                profileGradient = "Graphite"
                libraryLayout = PrettifyLibraryLayout.grid.rawValue
                compactTrackRows = false
                for binding in [$homeRecent, $homeArtists, $homeJumpBackIn, $homePlaylists, $homeMoreLike, $homeLibrary] {
                    binding.wrappedValue = true
                }
            } label: {
                Text("Reset to Spotify style")
                    .font(PrettifyFont.text(15, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 44)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.5)))
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.top, 28)
        }
    }

    private func toggleRow(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        SpotifyValueRow(title: title, subtitle: subtitle) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(PrettifyTheme.accent)
        }
    }

    /// Spotify-style pill selector.
    private func choice(_ options: [String], selection: Binding<String>) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let selected = selection.wrappedValue == option
                    Button { selection.wrappedValue = option } label: {
                        Text(option)
                            .font(PrettifyFont.text(14, weight: .semibold))
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .background(selected ? PrettifyTheme.accent : Color.white.opacity(0.12), in: Capsule())
                            .foregroundStyle(selected ? .black : .white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Sidebar pages

struct SpotifyRecentsScreen: View {
    @EnvironmentObject private var model: PhoneAppModel

    var body: some View {
        SpotifyPage(title: "Recents") {
            if model.recentlyPlayedTracks.isEmpty {
                Text("Songs you play show up here.")
                    .font(PrettifyFont.text(15, weight: .semibold))
                    .foregroundStyle(PrettifyTheme.subtle)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            }
            LazyVStack(spacing: 0) {
                ForEach(model.recentlyPlayedTracks) { track in
                    SpotifyTrackRow(track: track, queue: model.recentlyPlayedTracks, showArtwork: true)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct SpotifyListeningStatsScreen: View {
    @EnvironmentObject private var model: PhoneAppModel

    private struct ArtistPlays {
        let artist: MusicArtist
        let plays: Int
    }

    private var topArtists: [ArtistPlays] {
        var counts: [String: Int] = [:]
        for track in model.recentlyPlayedTracks {
            guard let artistID = model.album(id: track.albumID)?.artistID else { continue }
            counts[artistID, default: 0] += 1
        }
        var entries: [ArtistPlays] = []
        for (id, plays) in counts {
            if let artist = model.artist(id: id) { entries.append(ArtistPlays(artist: artist, plays: plays)) }
        }
        entries.sort { lhs, rhs in
            lhs.plays == rhs.plays ? lhs.artist.name < rhs.artist.name : lhs.plays > rhs.plays
        }
        return Array(entries.prefix(5))
    }

    var body: some View {
        SpotifyPage(title: "Listening stats") {
            Text("Your library at a glance")
                .prettifyTitle(22)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.top, 10)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                stat("Recently played", model.recentlyPlayedTracks.count, "music.note")
                stat("Liked songs", model.likedTracks.count, "heart.fill")
                stat("Artists followed", model.userState.followedArtistIDs?.count ?? 0, "person.2.fill")
                stat("Albums saved", model.userState.savedAlbumIDs?.count ?? 0, "square.stack.fill")
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            if !topArtists.isEmpty {
                SpotifySectionTitle(text: "Top artists lately")
                ForEach(Array(topArtists.enumerated()), id: \.element.artist.id) { index, entry in
                    NavigationLink(value: entry.artist) {
                        HStack(spacing: 14) {
                            Text("\(index + 1)")
                                .font(PrettifyFont.text(15, weight: .bold))
                                .foregroundStyle(PrettifyTheme.subtle)
                                .frame(width: 18)
                            SpotifyArtistArtwork(artist: entry.artist)
                                .frame(width: 52, height: 52)
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.artist.name)
                                    .font(PrettifyFont.text(16, weight: .semibold))
                                Text("\(entry.plays) of your last \(model.recentlyPlayedTracks.count) plays")
                                    .font(PrettifyFont.text(13, weight: .medium))
                                    .foregroundStyle(PrettifyTheme.subtle)
                            }
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 66)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func stat(_ title: String, _ count: Int, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 19))
                .foregroundStyle(PrettifyTheme.accent)
            Text("\(count)")
                .prettifyTitle(30)
            Text(title)
                .font(PrettifyFont.text(13, weight: .medium))
                .foregroundStyle(PrettifyTheme.subtle)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
