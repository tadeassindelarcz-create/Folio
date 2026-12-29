import FolioCore
import SwiftUI
import UniformTypeIdentifiers

/// SwiftUI has a type of the same name for animations. In this app the word means money.
typealias Transaction = FolioCore.Transaction

/// The pages in the sidebar.
enum Place: Hashable {
    case overview, holdings, activity
    case account(UUID)
}

/// The page of one investment, opened from a list.
struct HoldingLink: Hashable {
    var id: UUID
}

enum ActiveSheet: Identifiable {
    case transaction(TransactionDraft)
    /// Nil makes a new account.
    case account(Account?)
    case balance(BalanceEntry?, account: UUID?)
    case instrument(Instrument)
    case importing(ImportSession)

    var id: String {
        switch self {
        case .transaction(let draft): "transaction-\(draft.isNew)"
        case .account(let account): "account-\(account?.id.uuidString ?? "new")"
        case .balance(let entry, _): "balance-\(entry?.id.uuidString ?? "new")"
        case .instrument(let instrument): "instrument-\(instrument.id)"
        // The same for every file, so that the next one takes the place of the last without closing the sheet.
        case .importing: "importing"
        }
    }
}

/// Something that needs a yes before it happens, or that went wrong.
struct Notice: Identifiable {
    var id = UUID()
    var title: String
    var message: String
    var action: (title: String, isDestructive: Bool, run: () -> Void)?
}

/// Where the user is in the app, and the actions that every screen shares.
@MainActor @Observable
final class AppState {
    let workspace: Workspace

    var place: Place? = .overview {
        didSet { if place != oldValue { path = [] } }
    }
    var path: [HoldingLink] = []
    var sheet: ActiveSheet?
    var notice: Notice?

    var hidesAmounts: Bool {
        didSet { UserDefaults.standard.set(hidesAmounts, forKey: "hidesAmounts") }
    }

    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var waitingFiles: [URL] = []

    init(workspace: Workspace) {
        self.workspace = workspace
        hidesAmounts = UserDefaults.standard.bool(forKey: "hidesAmounts")
    }

    static func launch() -> AppState {
        #if DEBUG
        if let state = TestLaunch.state() { return state }
        #endif
        let state = AppState(workspace: Workspace())
        state.workspace.open()
        return state
    }

    // MARK: Editing

    /// Makes a change that Edit > Undo can take back.
    func edit(_ name: String, _ change: (inout Library) -> Void) {
        if let before = workspace.edit(change) { registerUndo(name, before) }
    }

    private func registerUndo(_ name: String, _ earlier: Library) {
        undoManager?.registerUndo(withTarget: self) { state in
            MainActor.assumeIsolated {
                let current = state.workspace.library
                state.workspace.replace(with: earlier)
                state.registerUndo(name, current)
            }
        }
        undoManager?.setActionName(name)
    }

    func show(_ instrument: UUID) { path.append(HoldingLink(id: instrument)) }

    // MARK: Adding

    func addTransaction(_ instrument: Instrument? = nil, account: UUID? = nil, kind: Transaction.Kind = .buy) {
        var chosen = account
        if chosen == nil, case .account(let id) = place { chosen = id }
        let accounts = workspace.library.accounts.filter(\.kind.holdsInvestments)
        if !accounts.contains(where: { $0.id == chosen }) {
            // The account that was used last is the best guess.
            let last = workspace.library.transactions.max { $0.date < $1.date }?.accountID
            chosen = accounts.first { $0.id == last }?.id ?? accounts.first?.id
        }
        sheet = .transaction(TransactionDraft(kind: kind, instrument: instrument, accountID: chosen, currency: workspace.baseCurrency))
    }

    func editTransaction(_ id: UUID) {
        guard let transaction = workspace.library.transactions.first(where: { $0.id == id }) else { return }
        sheet = .transaction(TransactionDraft(transaction, instrument: workspace.library.instrument(transaction.instrumentID)))
    }

    func addBalance(to account: UUID? = nil) {
        var chosen = account
        if chosen == nil, case .account(let id) = place { chosen = id }
        sheet = .balance(nil, account: chosen)
    }

    // MARK: Removing

    func deleteTransactions(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        edit(ids.count == 1 ? "Delete Transaction" : "Delete \(ids.count) Transactions") { $0.removeTransactions(ids) }
    }

    func askToDelete(_ account: Account) {
        let count = workspace.library.transactions.count { $0.accountID == account.id }
        let balances = workspace.library.balances.count { $0.accountID == account.id }
        var parts: [String] = []
        if count > 0 { parts.append(count == 1 ? "1 transaction" : "\(count) transactions") }
        if balances > 0 { parts.append(balances == 1 ? "1 balance" : "\(balances) balances") }
        notice = Notice(
            title: "Delete “\(account.name)”?",
            message: parts.isEmpty ? "The account is empty." : "Its \(parts.joined(separator: " and ")) will be deleted too. You can undo this.",
            action: ("Delete Account", true, { [weak self] in
                guard let self else { return }
                if place == .account(account.id) { place = .overview }
                edit("Delete Account") { $0.removeAccount(account.id) }
            }))
    }

    func askToUndo(_ record: ImportRecord) {
        notice = Notice(
            title: "Take back the import of “\(record.fileName)”?",
            message: "Everything it added is removed. Other transactions stay.",
            action: ("Take Back", true, { [weak self] in
                guard let self else { return }
                edit("Take Back Import") { $0.removeImport(record.id) }
                if case .account(let id) = place, workspace.library.account(id) == nil { place = .overview }
            }))
    }

    // MARK: Importing

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Import Statements"
        panel.message = "Choose one or more statements: CSV, Excel or PDF, also inside a zip file."
        panel.prompt = "Import"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Self.statementTypes
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    static let statementTypes: [UTType] =
        [.commaSeparatedText, .tabSeparatedText, .plainText, .pdf, .zip] + [UTType(filenameExtension: "xlsx"), UTType(filenameExtension: "csv")].compactMap { $0 }

    func importFiles(_ urls: [URL]) {
        let files = urls.filter { $0.isFileURL && !$0.hasDirectoryPath }
        guard !files.isEmpty else { return }
        waitingFiles += files
        if case .importing = sheet { return }
        nextImport()
    }

    /// How many files are still waiting after the current one.
    var filesLeft: Int { waitingFiles.count }

    func nextImport() {
        guard !waitingFiles.isEmpty else {
            if case .importing = sheet { sheet = nil }
            return
        }
        let url = waitingFiles.removeFirst()
        let session = ImportSession(fileName: url.lastPathComponent, library: workspace.library, currency: workspace.baseCurrency)
        sheet = .importing(session)
        Task { await session.read { try Data(contentsOf: url) } }
    }

    func cancelImports() {
        waitingFiles = []
        sheet = nil
    }

    func finish(_ session: ImportSession) {
        var record: ImportRecord?
        edit("Import “\(session.fileName)”") { record = session.apply(to: &$0) }
        if let record, waitingFiles.isEmpty { place = .account(record.accountID) }
        nextImport()
    }

    // MARK: Files

    func exportTransactions() {
        save(as: "Folio transactions.csv", type: .commaSeparatedText) { Data(TransactionExport.csv(self.workspace.library).utf8) }
    }

    func saveBackup() {
        save(as: "Folio backup \(Day(Date()).text).json", type: .json) { try LibraryStore.encode(self.workspace.library) }
    }

    private func save(as name: String, type: UTType, _ contents: () throws -> Data) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try contents().write(to: url, options: .atomic) } catch {
            notice = Notice(title: "The file could not be saved", message: error.localizedDescription)
        }
    }

    func chooseBackup() {
        let panel = NSOpenPanel()
        panel.title = "Restore Backup"
        panel.message = "Choose a Folio backup. It replaces everything that is in Folio now."
        panel.prompt = "Restore"
        panel.allowedContentTypes = [.json]
        panel.directoryURL = workspace.store.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let library = try LibraryStore.decode(Data(contentsOf: url))
            edit("Restore Backup") { $0 = library }
            place = .overview
        } catch LibraryStore.Problem.newer {
            notice = Notice(title: "This backup is too new", message: "It was made by a newer version of Folio. Update Folio and try again.")
        } catch {
            notice = Notice(title: "This is not a Folio backup", message: "Folio could not read “\(url.lastPathComponent)”. Nothing was changed.")
        }
    }

    // MARK: Sample

    func showSample() {
        undoManager?.removeAllActions(withTarget: self)
        workspace.showSample()
        place = .overview
    }

    func leaveSample() {
        undoManager?.removeAllActions(withTarget: self)
        workspace.leaveSample()
        place = .overview
    }
}
