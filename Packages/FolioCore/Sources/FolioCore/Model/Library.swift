import Foundation

/// Everything the user has entered or imported. This is the whole save file.
public struct Library: Codable, Hashable, Sendable {
    public static let currentVersion = 1

    public var version = Library.currentVersion
    public var accounts: [Account] = []
    public var instruments: [Instrument] = []
    public var transactions: [Transaction] = []
    public var balances: [BalanceEntry] = []
    public var imports: [ImportRecord] = []
    public var savedMappings: [SavedMapping] = []

    public init() {}

    public var isEmpty: Bool { accounts.isEmpty && transactions.isEmpty && balances.isEmpty }

    public func account(_ id: UUID?) -> Account? { accounts.first { $0.id == id } }
    public func instrument(_ id: UUID?) -> Instrument? { id.flatMap { id in instruments.first { $0.id == id } } }

    public mutating func upsert(_ account: Account) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) { accounts[index] = account }
        else { accounts.append(account) }
    }

    public mutating func upsert(_ instrument: Instrument) {
        if let index = instruments.firstIndex(where: { $0.id == instrument.id }) { instruments[index] = instrument }
        else { instruments.append(instrument) }
    }

    public mutating func upsert(_ transaction: Transaction) {
        if let index = transactions.firstIndex(where: { $0.id == transaction.id }) { transactions[index] = transaction }
        else { transactions.append(transaction) }
    }

    public mutating func upsert(_ balance: BalanceEntry) {
        if let index = balances.firstIndex(where: { $0.id == balance.id }) { balances[index] = balance }
        else { balances.append(balance) }
    }

    public mutating func removeTransactions(_ ids: Set<UUID>) {
        transactions.removeAll { ids.contains($0.id) }
        pruneInstruments()
    }

    public mutating func removeAccount(_ id: UUID) {
        accounts.removeAll { $0.id == id }
        transactions.removeAll { $0.accountID == id }
        balances.removeAll { $0.accountID == id }
        imports.removeAll { $0.accountID == id }
        pruneInstruments()
    }

    /// Takes back everything one import added. An account that the import created goes too,
    /// unless something else has been put in it since.
    public mutating func removeImport(_ id: UUID) {
        guard let record = imports.first(where: { $0.id == id }) else { return }
        transactions.removeAll { $0.importID == id }
        balances.removeAll { $0.importID == id }
        imports.removeAll { $0.id == id }
        if record.createdAccount,
            !transactions.contains(where: { $0.accountID == record.accountID }),
            !balances.contains(where: { $0.accountID == record.accountID }) {
            accounts.removeAll { $0.id == record.accountID }
        }
        pruneInstruments()
    }

    /// Drops instruments that nothing refers to any more.
    public mutating func pruneInstruments() {
        let used = Set(transactions.compactMap(\.instrumentID))
        instruments.removeAll { !used.contains($0.id) }
    }
}

/// One imported file, kept so that it can be undone later.
public struct ImportRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var fileName: String
    public var source: String
    public var accountID: UUID
    public var createdAccount: Bool
    public var transactionCount: Int
    public var balanceCount: Int

    public init(
        id: UUID = UUID(), date: Date, fileName: String, source: String, accountID: UUID,
        createdAccount: Bool, transactionCount: Int, balanceCount: Int
    ) {
        self.id = id
        self.date = date
        self.fileName = fileName
        self.source = source
        self.accountID = accountID
        self.createdAccount = createdAccount
        self.transactionCount = transactionCount
        self.balanceCount = balanceCount
    }
}
