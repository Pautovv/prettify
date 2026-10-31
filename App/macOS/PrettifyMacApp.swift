import SwiftUI
import AppKit

private final class PrettifyMacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let icon = NSImage(contentsOf: iconURL) else { return }
        NSApp.applicationIconImage = icon
    }
}

@main
struct PrettifyMacApp: App {
    @NSApplicationDelegateAdaptor(PrettifyMacAppDelegate.self) private var appDelegate
    @StateObject private var model = MacLibraryModel()
    @StateObject private var router = MacRouter()

    var body: some Scene {
        WindowGroup {
            MacRootView()
                .environmentObject(model)
                .environmentObject(router)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1080, minHeight: 700)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1380, height: 880)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { router.open(.settings) }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Playlist") {
                    let id = model.createPlaylist()
                    router.open(.playlist(id))
                    router.edit(.playlist(id))
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandMenu("Go") {
                Button("Back") { router.goBack() }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(router.backStack.isEmpty)
                Button("Forward") { router.goForward() }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(router.forwardStack.isEmpty)
                Divider()
                Button("Home") { router.open(.home) }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Search") {
                    router.open(.search)
                    router.searchFocusRequest += 1
                }
                .keyboardShortcut("l", modifiers: .command)
                Button("Liked Songs") { router.open(.liked) }
                    .keyboardShortcut("2", modifiers: .command)
                Divider()
                Button("Rescan Music Folder") { model.rescan() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isScanning)
            }
        }

        MenuBarExtra("prettify", systemImage: "waveform.circle.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Text("prettify")
                    .font(.headline)
                ServerStatusLabel(status: model.server.status)
                Divider()
                Button("Rescan") { model.rescan() }
                    .disabled(model.isScanning)
                Button("Open prettify") {
                    NSApp.activate(ignoringOtherApps: true)
                }
                Divider()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .padding(8)
        }
    }
}
