import FolioCore
import SwiftUI

/// The menu bar.
struct AppCommands: Commands {
    var state: AppState

    static let website = URL(string: "https://github.com/tadeassindelarcz-create/Folio")!

    private var isLocked: Bool { state.workspace.openProblem != nil }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Investment…") { state.addTransaction() }
                .keyboardShortcut("n").disabled(isLocked)
            Button("Add Bank Balance…") { state.addBalance() }
                .keyboardShortcut("b", modifiers: [.command, .shift]).disabled(isLocked)
            Button("Add Account…") { state.sheet = .account(nil) }.disabled(isLocked)
            Divider()
            Button("Import Statements…") { state.chooseFiles() }
                .keyboardShortcut("o").disabled(isLocked)
        }
        CommandGroup(replacing: .importExport) {
            Button("Export Transactions…") { state.exportTransactions() }.disabled(state.workspace.library.transactions.isEmpty)
            Button("Save Backup…") { state.saveBackup() }.disabled(state.workspace.library.isEmpty)
            Button("Restore Backup…") { state.chooseBackup() }.disabled(isLocked || state.workspace.isSample)
        }
        CommandGroup(before: .sidebar) {
            Button("Overview") { state.place = .overview }.keyboardShortcut("1")
            Button("Holdings") { state.place = .holdings }.keyboardShortcut("2")
            Button("Activity") { state.place = .activity }.keyboardShortcut("3")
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
