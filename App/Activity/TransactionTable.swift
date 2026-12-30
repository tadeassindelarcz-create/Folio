import FolioCore
import SwiftUI

/// A list of transactions that can be sorted, changed and deleted.
struct TransactionTable: View {
    @Environment(AppState.self) private var state
    var transactions: [Transaction]
    @State private var rows: [TransactionRow] = []
    @State private var selection: Set<UUID> = []
    @State private var order = [KeyPathComparator(\TransactionRow.date, order: .reverse)]
    @State private var columns: TableColumnCustomization<TransactionRow>

    init(transactions: [Transaction], showsInstrument: Bool = true, showsAccount: Bool = true) {
        self.transactions = transactions
        var columns = TableColumnCustomization<TransactionRow>()
        if !showsInstrument { columns[visibility: "investment"] = .hidden }
        if !showsAccount { columns[visibility: "account"] = .hidden }
        _columns = State(initialValue: columns)
    }

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $order, columnCustomization: $columns) {
            TableColumn("Date", value: \.date) { Text(Format.day($0.date)).monospacedDigit() }
                .width(min: 96, ideal: 105, max: 140).customizationID("date")
            TableColumn("Type", value: \.kind) { KindCell(kind: $0.transaction.kind) }
                .width(min: 80, ideal: 110, max: 150).customizationID("type")
            TableColumn("Investment", value: \.name) { InvestmentCell(row: $0) }
                .width(min: 130, ideal: 220).customizationID("investment")
            TableColumn("Quantity", value: \.quantity) { QuantityCell(quantity: $0.transaction.quantity) }
                .width(min: 70, ideal: 90).customizationID("quantity")
            TableColumn("Price", value: \.price) { PriceCell(transaction: $0.transaction) }
                .width(min: 88, ideal: 95).customizationID("price")
            TableColumn("Total", value: \.sortTotal) { TotalCell(row: $0) }
                .width(min: 90, ideal: 110).customizationID("total")
            TableColumn("Fee", value: \.fee) { AmountCell(value: $0.fee == 0 ? nil : $0.fee, currency: $0.transaction.currency) }
                .width(min: 60, ideal: 70).customizationID("fee").defaultVisibility(.hidden)
            TableColumn("Account", value: \.account) { Text($0.account).foregroundStyle(.secondary).lineLimit(1) }
                .width(min: 90, ideal: 130).customizationID("account")
            TableColumn("Note", value: \.note) { Text($0.note).foregroundStyle(.secondary).lineLimit(1).help($0.note) }
                .width(min: 80, ideal: 140).customizationID("note").defaultVisibility(.hidden)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if ids.count == 1, let id = ids.first { Button("Edit…") { state.editTransaction(id) } }
            if !ids.isEmpty { Button("Delete", role: .destructive) { state.deleteTransactions(ids) } }
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { state.editTransaction(id) }
        }
        .onDeleteCommand { state.deleteTransactions(selection) }
        .onChange(of: transactions, initial: true) { makeRows() }
        .onChange(of: state.workspace.library.instruments) { makeRows() }
        .onChange(of: state.workspace.library.accounts) { makeRows() }
        .onChange(of: order) { rows.sort(using: order) }
    }

    private func makeRows() {
        let library = state.workspace.library
        let instruments = Dictionary(library.instruments.map { ($0.id, $0) }) { first, _ in first }
        let accounts = Dictionary(library.accounts.map { ($0.id, $0.name) }) { first, _ in first }
        rows = transactions.map { transaction in
            TransactionRow(
                transaction: transaction, instrument: transaction.instrumentID.flatMap { instruments[$0] },
                account: accounts[transaction.accountID] ?? "")
        }
        .sorted(using: order)
        selection.formIntersection(transactions.map(\.id))
    }
}

/// A transaction with the values that the table sorts by.
struct TransactionRow: Identifiable {
    var transaction: Transaction
    var instrument: Instrument?
    var account: String

    var id: UUID { transaction.id }
    var date: Date { transaction.date }
    var kind: String { transaction.kind.title }
    var name: String { instrument?.name ?? "" }
    var quantity: Double { transaction.quantity.doubleValue }
    var price: Double { transaction.price?.doubleValue ?? 0 }
    var fee: Double { transaction.fee.doubleValue }
    var note: String { transaction.note }
    var sortTotal: Double { total ?? 0 }

    /// True when money left or reached the account.
    var movesCash: Bool {
        switch transaction.kind {
        case .reward, .transferIn, .transferOut, .split: false
        case .fee, .tax: transaction.quantity == 0
        default: true
        }
    }

    /// The change to the account's cash. For units that moved without money, what they were worth.
    var total: Double? { movesCash ? transaction.cashEffect.doubleValue : transaction.grossAmount?.doubleValue }
}

private struct KindCell: View {
    var kind: Transaction.Kind

    var body: some View {
        Label { Text(kind.title) } icon: { Image(systemName: kind.symbol).foregroundStyle(.secondary) }
    }
}

extension Transaction.Kind {
    var symbol: String {
        switch self {
        case .buy: "arrow.down.circle"
        case .sell: "arrow.up.circle"
        case .dividend: "leaf"
        case .interest: "percent"
        case .reward: "gift"
        case .deposit: "plus.circle"
        case .withdrawal: "minus.circle"
        case .transferIn: "arrow.right.to.line"
        case .transferOut: "arrow.right"
        case .split: "arrow.triangle.branch"
        case .fee: "tag"
        case .tax: "building.columns"
        }
    }
}

private struct InvestmentCell: View {
    var row: TransactionRow

    var body: some View {
        if let instrument = row.instrument {
            HStack(spacing: 6) {
                Text(instrument.name).lineLimit(1)
                if instrument.symbol != instrument.name { Text(instrument.symbol).foregroundStyle(.secondary).lineLimit(1) }
            }
        } else {
            Text(row.note.isEmpty ? "–" : row.note).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

private struct PriceCell: View {
    var transaction: Transaction

    var body: some View {
        Text(transaction.price.map { Format.price($0.doubleValue, transaction.priceCurrency ?? transaction.currency) } ?? "–")
            .monospacedDigit()
            .foregroundStyle(transaction.price == nil ? .secondary : .primary)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct TotalCell: View {
    var row: TransactionRow

    var body: some View {
        MoneyText(row.total, row.transaction.currency, signed: row.movesCash)
            .monospacedDigit()
            .foregroundStyle(row.movesCash ? .primary : .secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .help(row.movesCash ? "Fee and tax included" : "What the units were worth")
    }
}
