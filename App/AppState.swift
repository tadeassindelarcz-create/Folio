import FolioCore
import OSLog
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
    static let current = launch()
    /// Never holds names or amounts.
    static let log = Logger(subsystem: "io.github.tadeassindelarcz-create.Folio", category: "app")

    let workspace: Workspace
    @ObservationIgnored let defaults: UserDefaults

    var place: Place? = .overview {
        didSet { if place != oldValue { path = [] } }
    }
    var path: [HoldingLink] = []
    var sheet: ActiveSheet? {
        didSet { if sheet == nil, !waitingFiles.isEmpty { importLater() } }
    }
    var notice: Notice?

    var hidesAmounts: Bool {
        didSet { defaults.set(hidesAmounts, forKey: "hidesAmounts") }
    }

    @ObservationIgnored weak var undoManager: UndoManager?
    /// Shows the main window. Only SwiftUI knows how, so it is filled in from there.
    @ObservationIgnored var openWindow: () -> Void = {}
    /// Files that start the app arrive before there is a window to show them in.
    @ObservationIgnored private var hasWindow = false
    @ObservationIgnored private var waitingFiles: [URL] = []
    /// The file on the screen.
    @ObservationIgnored private var openFile: URL?

    init(workspace: Workspace, defaults: UserDefaults = .standard) {
        self.workspace = workspace
        self.defaults = defaults
        hidesAmounts = defaults.bool(forKey: "hidesAmounts")
    }

    private static func launch() -> AppState {
        #if DEBUG
        if let state = TestLaunch.state() { return state }
        #endif
        let state = AppState(workspace: Workspace())
        state.workspace.open()
        return state
    }

    // MARK: Moving around

    func go(to place: Place) {
        self.place = place
        path = []
    }

    func show(_ instrument: UUID) { path.append(HoldingLink(id: instrument)) }

    /// After an undo the account on the screen may no longer exist.
    private func leaveMissingAccount() {
        if case .account(let id) = place, workspace.library.account(id) == nil { go(to: .overview) }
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
                state.leaveMissingAccount()
            }
        }
        undoManager?.setActionName(name)
    }

    // MARK: Adding

    /// What the user adds belongs with their own data and would be lost in the sample.
    private func useOwnData() {
        if workspace.isSample { leaveSample() }
    }

    func addTransaction(_ instrument: Instrument? = nil) {
        if instrument == nil { useOwnData() }
        var chosen: UUID?
        if case .account(let id) = place { chosen = id }
        let accounts = workspace.library.accounts.filter(\.kind.holdsInvestments)
        if !accounts.contains(where: { $0.id == chosen }) {
            // The account that was used last is the best guess.
            let last = workspace.library.transactions.max { $0.date < $1.date }?.accountID
            chosen = accounts.first { $0.id == last }?.id ?? accounts.first?.id
        }
        let currency = workspace.library.account(chosen)?.currency ?? workspace.baseCurrency
        sheet = .transaction(TransactionDraft(instrument: instrument, accountID: chosen, currency: currency))
    }

    func addAccount() {
        useOwnData()
        sheet = .account(nil)
    }

    func editTransaction(_ id: UUID) {
        guard let transaction = workspace.library.transactions.first(where: { $0.id == id }) else { return }
        sheet = .transaction(TransactionDraft(transaction, instrument: workspace.library.instrument(transaction.instrumentID)))
    }

    func addBalance(to account: UUID? = nil) {
        if account == nil { useOwnData() }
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
                if place == .account(account.id) { go(to: .overview) }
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
                leaveMissingAccount()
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
        guard !files.isEmpty, workspace.openProblem == nil else { return }
        useOwnData()
        // The system can announce one file twice.
        for file in files where !waitingFiles.contains(file) && (sheet == nil || file != openFile) { waitingFiles.append(file) }
        // Something that is being typed comes first.
        if sheet == nil, hasWindow { nextImport() }
    }

    func windowAppeared() {
        Self.log.notice("Window appeared, \(self.waitingFiles.count) files waiting")
        hasWindow = true
        if sheet == nil, !waitingFiles.isEmpty { importLater() }
    }

    /// A new sheet can only open once the last one is out of the way.
    private func importLater() {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if sheet == nil, !waitingFiles.isEmpty { nextImport() }
        }
    }

    /// How many files are still waiting after the current one.
    var filesLeft: Int { waitingFiles.count }

    func nextImport() {
        guard !waitingFiles.isEmpty else {
            if case .importing = sheet { sheet = nil }
            return
        }
        let url = waitingFiles.removeFirst()
        openFile = url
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
        if let record, waitingFiles.isEmpty { go(to: .account(record.accountID)) }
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
            go(to: .overview)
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
        go(to: .overview)
    }

    func leaveSample() {
        undoManager?.removeAllActions(withTarget: self)
        workspace.leaveSample()
        go(to: .overview)
    }
}
