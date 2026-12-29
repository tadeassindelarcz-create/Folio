import FolioCore
import SwiftUI

@main
struct FolioApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var state = AppState.launch()

    var body: some Scene {
        Window("Folio", id: "main") {
            RootView()
                .environment(state)
                .environment(\.hidesAmounts, state.hidesAmounts)
                .defaultAppStorage(state.defaults)
                .frame(minWidth: 880, minHeight: 560)
                .onOpenURL { state.importFiles([$0]) }
                .onAppear { delegate.onQuit = { state.workspace.close() } }
        }
        .defaultSize(width: 1200, height: 800)
        .commands { AppCommands(state: state) }

        Settings {
            SettingsView().environment(state)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onQuit: () -> Void = {}

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) { onQuit() }
}
