import FolioCore
import SwiftUI

@main
struct FolioApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var state = AppState.current

    var body: some Scene {
        Window("Folio", id: "main") {
            RootView()
                .environment(state)
                .environment(\.hidesAmounts, state.hidesAmounts)
                .defaultAppStorage(state.defaults)
                .frame(minWidth: 880, minHeight: 560)
                .onOpenURL { state.importFiles([$0]) }
        }
        .defaultSize(width: 1200, height: 800)
        .commands { AppCommands(state: state) }

        Settings {
            SettingsView().environment(state)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        // Started by opening a statement in the Finder, the app gets no window by itself.
        Task {
            if !NSApp.windows.contains(where: \.isVisible) { AppState.current.openWindow() }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) { AppState.current.importFiles(urls) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) { AppState.current.workspace.close() }
}
