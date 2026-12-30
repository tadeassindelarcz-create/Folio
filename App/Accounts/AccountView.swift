import FolioCore
import SwiftUI

/// One account: what is in it, and where its numbers come from.
struct AccountView: View {
    @Environment(AppState.self) private var state
    var id: UUID

    var body: some View {
        let portfolio = state.workspace.portfolio
        if let summary = portfolio.accounts.first(where: { $0.id == id }) {
            AccountPage(summary: summary, currency: portfolio.baseCurrency)
        } else {
            ContentUnavailableView("This account is gone", systemImage: "folder.badge.questionmark")
        }
    }
}

private struct AccountPage: View {
    @Environment(AppState.self) private var state
    var summary: AccountSummary
    var currency: String

    private var account: Account { summary.account }

    var body: some View {
        let library = state.workspace.library
        let holdings = state.workspace.holdings(in: account.id)
        let transactions = library.transactions.filter { $0.accountID == account.id }
        let balances = library.balances.filter { $0.accountID == account.id }.sorted { $0.date > $1.date }
        let imports = library.imports.filter { $0.accountID == account.id }.sorted { $0.date > $1.date }
        Page {
            if summary.isCashIncomplete {
                Banner(
                    symbol: "clock.arrow.circlepath", title: "Some history is missing",
                    message: "This account's cash comes out below zero, so it is not counted. Import the earlier statements, or enter what is there now."
                ) { Button("Enter Balance…") { state.addBalance(to: account.id) } }
            }
            header
            if !holdings.isEmpty { AccountHoldings(holdings: holdings, currency: currency) }
            CashCard(summary: summary, currency: currency, balances: balances)
            if !transactions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Activity").font(.headline).padding(.horizontal, 16).padding(.top, 14)
                    TransactionTable(transactions: transactions, showsAccount: false).frame(height: min(420, 70 + CGFloat(transactions.count) * 30))
                }
                .card(padding: 0)
            }
            if !imports.isEmpty { ImportsCard(imports: imports) }
        }
        .navigationTitle(account.name)
        .navigationSubtitle([account.kind.title, account.institution].filter { !$0.isEmpty && $0 != account.name }.joined(separator: " · "))
        .toolbar {
            ToolbarItem {
                Button("Edit Account", systemImage: "slider.horizontal.3") { state.sheet = .account(account) }
                    .help("Change the name, type or currency")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Total").font(.headline).foregroundStyle(.secondary)
            MoneyText(summary.knownTotal, currency).font(.system(size: 40, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
            if account.kind.holdsInvestments {
                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        Text("Investments").foregroundStyle(.secondary)
                        MoneyText(summary.knownTotal == nil ? nil : summary.investments, currency)
                    }
                    HStack(spacing: 4) {
                        Text("Cash").foregroundStyle(.secondary)
                        MoneyText(summary.knownTotal == nil ? nil : summary.cash, currency)
                    }
                }
                .font(.callout)
            }
        }
    }
}

private struct AccountHoldings: View {
    @Environment(AppState.self) private var state
    var holdings: [Workspace.AccountHolding]
    var currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Holdings").font(.headline).padding(.bottom, 6)
            ForEach(holdings) { holding in
                Button { state.show(holding.id) } label: { Row(holding: holding, currency: currency) }.buttonStyle(.plain)
                if holding.id != holdings.last?.id { Divider() }
            }
        }
        .card()
    }

    private struct Row: View {
        var holding: Workspace.AccountHolding
        var currency: String

        var body: some View {
            HStack(spacing: 10) {
                AssetBadge(assetClass: holding.instrument.assetClass)
                VStack(alignment: .leading, spacing: 1) {
                    Text(holding.instrument.name).lineLimit(1)
                    QuantityText(quantity: holding.quantity, symbol: holding.instrument.symbol).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    MoneyText(holding.value, currency).monospacedDigit()
                    ChangeText(amount: holding.gain, ratio: holding.gainRatio, currency: currency).font(.callout).monospacedDigit()
                }
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The money in an account, and every balance that was entered or imported.
private struct CashCard: View {
    @Environment(AppState.self) private var state
    var summary: AccountSummary
    var currency: String
    var balances: [BalanceEntry]
    @State private var showsAll = false

    private var account: Account { summary.account }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Cash").font(.headline)
                Spacer()
                Button("Enter Balance…") { state.addBalance(to: account.id) }
            }
            if summary.cashLines.isEmpty {
                Text(
                    account.cashPolicy == .followsTransactions
                        ? "Nothing left after all transactions." : "No balance entered yet, so no cash is counted.")
                .foregroundStyle(.secondary)
            }
            ForEach(summary.cashLines) { line in
                HStack {
                    Text(line.key.pocket.isEmpty ? line.key.currency : "\(line.key.pocket) (\(line.key.currency))")
                    Spacer()
                    if line.key.currency != currency { MoneyText(line.amount.doubleValue, line.key.currency).foregroundStyle(.secondary) }
                    MoneyText(line.value, currency).frame(minWidth: 110, alignment: .trailing)
                }
                .monospacedDigit()
            }
            if account.kind.holdsInvestments {
                Divider()
                Toggle("Work out the cash from the transactions", isOn: followsTransactions)
                Text("Turn this on only when deposits and withdrawals are listed too. Otherwise the cash is the last balance you entered.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !balances.isEmpty {
                Divider()
                Text("Balances").foregroundStyle(.secondary)
                ForEach(showsAll ? balances : Array(balances.prefix(6))) { BalanceRow(entry: $0) }
                if balances.count > 6 {
                    Button(showsAll ? "Show Fewer" : "Show All \(balances.count)") { showsAll.toggle() }.buttonStyle(.link)
                }
            }
        }
        .card()
    }

    private var followsTransactions: Binding<Bool> {
        Binding(
            get: { account.cashPolicy == .followsTransactions },
            set: { isOn in
                var changed = account
                changed.cashPolicy = isOn ? .followsTransactions : .enteredBalances
                state.edit("Change Cash") { $0.upsert(changed) }
            })
    }

    private struct BalanceRow: View {
        @Environment(AppState.self) private var state
        var entry: BalanceEntry
        @State private var isHovered = false

        var body: some View {
            HStack {
                Text(Format.day(entry.date))
                if !entry.pocket.isEmpty { Text(entry.pocket).foregroundStyle(.secondary) }
                Spacer()
                HStack(spacing: 4) {
                    Button("Edit", systemImage: "pencil") { state.sheet = .balance(entry, account: entry.accountID) }
                    Button("Delete", systemImage: "trash") { delete() }
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).opacity(isHovered ? 1 : 0)
                MoneyText(entry.amount.doubleValue, entry.currency).monospacedDigit()
            }
            .contentShape(.rect)
            .onHover { isHovered = $0 }
            .contextMenu {
                Button("Edit…") { state.sheet = .balance(entry, account: entry.accountID) }
                Button("Delete", role: .destructive) { delete() }
            }
        }

        private func delete() { state.edit("Delete Balance") { library in library.balances.removeAll { $0.id == entry.id } } }
    }
}

private struct ImportsCard: View {
    @Environment(AppState.self) private var state
    var imports: [ImportRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Imports").font(.headline)
            ForEach(imports) { record in
                HStack(spacing: 10) {
                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(record.fileName).lineLimit(1).truncationMode(.middle)
                        Text(detail(record)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button("Take Back…") { state.askToUndo(record) }
                }
            }
        }
        .card()
    }

    private func detail(_ record: ImportRecord) -> String {
        var parts = [record.source, Format.day(record.date)]
        if record.transactionCount > 0 { parts.append(Format.count(record.transactionCount, "transaction", "transactions")) }
        if record.balanceCount > 0 { parts.append(Format.count(record.balanceCount, "balance", "balances")) }
        return parts.joined(separator: " · ")
    }
}
