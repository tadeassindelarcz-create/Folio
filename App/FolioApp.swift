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
        #if DEBUG
        TestLaunch.chooseAppearance()
        #endif
        // Started by opening a statement in the Finder, the app gets no window by itself.
        Task {
            if !NSApp.windows.contains(where: \.isVisible) { AppState.current.openWindow() }
        }
    }

    /// Statements that are opened from the Finder or dropped on the Dock icon. SwiftUI's own `onOpenURL` misses the ones that start the app.
    func application(_ application: NSApplication, open urls: [URL]) {
        AppState.log.notice("Asked to open \(urls.count) files")
        AppState.current.importFiles(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) { AppState.current.workspace.close() }
}
