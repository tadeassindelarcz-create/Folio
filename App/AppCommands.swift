import FolioCore
import SwiftUI

/// The menu bar.
struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var state: AppState

    static let website = URL(string: "https://github.com/tadeassindelarcz-create/Folio")!

    private var isLocked: Bool { state.workspace.openProblem != nil }
    private var isSample: Bool { state.workspace.isSample }

    var body: some Commands {
        let _ = state.openWindow = { openWindow(id: "main") }
        CommandGroup(after: .appInfo) {
            Link("Check for a New Version…", destination: Self.website.appending(path: "releases/latest"))
        }
        CommandGroup(replacing: .newItem) {
            Button("Add Investment…") { state.addTransaction() }
                .keyboardShortcut("n").disabled(isLocked)
            Button("Add Bank Balance…") { state.addBalance() }
                .keyboardShortcut("b", modifiers: [.command, .shift]).disabled(isLocked)
            Button("Add Account…") { state.addAccount() }.disabled(isLocked)
            Divider()
            Button("Import Statements…") { state.chooseFiles() }
                .keyboardShortcut("o").disabled(isLocked)
        }
        CommandGroup(replacing: .importExport) {
            Button("Export Transactions…") { state.exportTransactions() }.disabled(isSample || state.workspace.library.transactions.isEmpty)
            Button("Save Backup…") { state.saveBackup() }.disabled(isSample || state.workspace.library.isEmpty)
            Button("Restore Backup…") { state.chooseBackup() }.disabled(isLocked || isSample)
        }
        CommandGroup(before: .sidebar) {
            Button("Overview") { state.go(to: .overview) }.keyboardShortcut("1")
            Button("Holdings") { state.go(to: .holdings) }.keyboardShortcut("2")
            Button("Activity") { state.go(to: .activity) }.keyboardShortcut("3")
            Divider()
            Button(state.hidesAmounts ? "Show Amounts" : "Hide Amounts") { state.hidesAmounts.toggle() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Refresh Prices") { state.workspace.refreshPrices() }.keyboardShortcut("r")
            Divider()
        }
        SidebarCommands()
        CommandGroup(replacing: .help) {
            Link("Folio Help on GitHub", destination: Self.website)
        }
    }
}
