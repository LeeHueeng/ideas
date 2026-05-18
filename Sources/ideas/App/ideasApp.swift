import SwiftUI
import AppKit

@main
struct IdeasApp: App {
    @StateObject private var appState = AppState()

    init() {
        // Without an .app bundle, macOS treats this as a background-only
        // executable and skips the Dock icon. Force a regular activation
        // policy so the app appears in the Dock and ⌘-Tab switcher.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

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
