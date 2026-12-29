import Foundation
import Observation

/// One file on its way in: read, matched by hand if needed, then reviewed.
@MainActor @Observable
public final class ImportSession: Identifiable {
    public enum Step: Equatable, Sendable {
        case reading
        /// The layout is new, so the user says what each column means.
        case columns
        case review
        case failed(String)
    }

    public let fileName: String
    public private(set) var step = Step.reading
    /// What an import would do. The review may switch single rows on and off.
    public var plan: ImportPlan?

    // MARK: Choices

    /// Where to put everything. Nil makes a new account.
    public var accountID: UUID? {
        didSet { if accountID != oldValue { makePlan() } }
    }
    public var newAccountName = ""
    /// For amounts that the file gives without a currency.
    public var currency: String {
        didSet { if currency != oldValue { makePlan() } }
    }

    // MARK: Matching columns

    /// Tables that could hold transactions.
    public private(set) var sheets: [Sheet] = []
    public var sheetIndex = 0 {
        didSet { if sheetIndex != oldValue, let sheet { mapping = ColumnMapping.guess(for: sheet) } }
    }
    public var mapping = ColumnMapping(headerRow: 0, columns: [:])

    public var sheet: Sheet? { sheets.indices.contains(sheetIndex) ? sheets[sheetIndex] : nil }

    @ObservationIgnored public private(set) var statement: ParsedStatement?
    @ObservationIgnored private var library: Library
    /// True when the columns were matched by hand in this session, so that they can be remembered.
    @ObservationIgnored private var matchedByHand = false

    public init(fileName: String, library: Library, currency: String) {
        self.fileName = fileName
        self.library = library
        self.currency = currency
    }

    // MARK: Steps

    public func read(_ load: @escaping @Sendable () throws -> Data) async {
        let name = fileName
        let mappings = library.savedMappings
        let outcome = await Task.detached(priority: .userInitiated) { Self.read(name, load, mappings) }.value
        switch outcome {
        case .statement(let statement): review(statement)
        case .unknown(let tables):
            sheets = tables
            mapping = ColumnMapping.guess(for: tables[0])
            step = .columns
        case .failed(let message): step = .failed(message)
        }
    }

    private enum Outcome: Sendable {
        case statement(ParsedStatement)
        case unknown([Sheet])
        case failed(String)
    }

    private nonisolated static func read(_ name: String, _ load: () throws -> Data, _ mappings: [SavedMapping]) -> Outcome {
        do {
            let document = try StatementDocument.read(fileName: name, data: try load())
            do {
                return .statement(try StatementImporter.parse(document))
            } catch ImportError.notRecognized {
                let tables = document.sheets.filter { $0.rows.count > 1 && $0.rows.contains { $0.count > 1 } }
                    .sorted { ColumnMapping.guess(for: $0).columns.count > ColumnMapping.guess(for: $1).columns.count }
                guard !tables.isEmpty else {
                    return .failed("Folio does not know this layout, and there is no table in it. If the app can export CSV or Excel, try that.")
                }
                for table in tables {
                    for saved in mappings where ColumnMapping.signature(of: table, headerRow: saved.mapping.headerRow) == saved.signature {
                        return .statement(saved.mapping.read(table, assumedCurrency: nil))
                    }
                }
                return .unknown(tables)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Goes on with the columns as they are matched now.
    public func confirmColumns() {
        guard let sheet, mapping.problem == nil else { return }
        matchedByHand = true
        review(mapping.read(sheet, assumedCurrency: nil))
    }

    public func backToColumns() {
        plan = nil
        step = .columns
    }

    public var canGoBack: Bool { step == .review && matchedByHand }

    private func review(_ statement: ParsedStatement) {
        self.statement = statement
        accountID = ImportPlan.suggestedAccount(for: statement, in: library)?.id
        makePlan()
        step = .review
    }

    private func makePlan() {
        guard let statement else { return }
        let plan = ImportPlan(statement: statement, fileName: fileName, library: library, account: library.account(accountID), currency: currency)
        if plan.isNewAccount { newAccountName = plan.account.name }
        self.plan = plan
    }

    // MARK: Result

    /// Puts the reviewed rows into the library.
    @discardableResult
    public func apply(to library: inout Library) -> ImportRecord? {
        guard var plan else { return nil }
        let name = newAccountName.trimmingCharacters(in: .whitespacesAndNewlines)
        if plan.isNewAccount, !name.isEmpty { plan.account.name = name }
        if matchedByHand, let sheet {
            let signature = ColumnMapping.signature(of: sheet, headerRow: mapping.headerRow)
            library.savedMappings.removeAll { $0.signature == signature }
            library.savedMappings.append(SavedMapping(signature: signature, mapping: mapping))
        }
        return plan.apply(to: &library)
    }
}
