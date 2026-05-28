import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Without an .app bundle, macOS treats this as a background-only
        // executable and skips the Dock icon. Force a regular activation
        // policy so the app appears in the Dock and ⌘-Tab switcher.
        NSApp.setActivationPolicy(.regular)

        // The bare executable has no .icns to read, so set the Dock /
        // ⌘-Tab icon at runtime from the bundled image resource. This must
        // happen after launch — setting it in App.init() is too early and
        // the Dock tile ignores it.
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "png"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
            NSApp.dockTile.display()
            FileHandle.standardError.write(Data("[icon] set from \(url.path)\n".utf8))
        } else {
            FileHandle.standardError.write(Data("[icon] AppIcon.png NOT found via Bundle.module\n".utf8))
        }

        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct IdeasApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup("ideas") {
            RootView()
                .environmentObject(appState)
                .frame(minWidth: 1100, minHeight: 720)
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project") {
                    appState.createNewProject()
                }
                .keyboardShortcut("n", modifiers: [.command])
            }
            CommandGroup(after: .appSettings) {
                Button("CLI Settings…") {
                    appState.openCLISettings()
                }
                .keyboardShortcut(",", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .environmentObject(appState)
        }
    }
}
