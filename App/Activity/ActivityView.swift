import FolioCore
import SwiftUI

/// Every transaction, in all accounts.
struct ActivityView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all, trades, income, cash

        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .trades: "Trades"
            case .income: "Income"
            case .cash: "Money in and out"
            }
        }

        func allows(_ kind: Transaction.Kind) -> Bool {
            switch self {
            case .all: true
            case .trades: kind.movesUnits && kind != .reward
            case .income: [.dividend, .interest, .reward].contains(kind)
            case .cash: [.deposit, .withdrawal, .fee, .tax].contains(kind)
            }
        }
    }

    @Environment(AppState.self) private var state
    @State private var filter = Filter.all
    @State private var account: UUID?
    @State private var search = ""

    var body: some View {
        let library = state.workspace.library
        let shown = transactions(library)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Type", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if library.accounts.count > 1 {
                    Picker("Account", selection: $account) {
                        Text("All accounts").tag(UUID?.none)
                        ForEach(library.accounts) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    .labelsHidden().fixedSize()
                }
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            TransactionTable(transactions: shown)
                .overlay {
                    if shown.isEmpty {
                        if search.isEmpty {
                            ContentUnavailableView(
                                "Nothing here", systemImage: "list.bullet", description: Text("Add an investment or import a statement."))
                        } else {
                            ContentUnavailableView.search(text: search)
                        }
                    }
                }
        }
        .navigationTitle("Activity")
        .navigationSubtitle(Format.count(shown.count, "transaction", "transactions"))
        .searchable(text: $search, prompt: "Name, ticker or note")
    }

    private func transactions(_ library: Library) -> [Transaction] {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        let found = Set(
            library.instruments.filter { instrument in
                [instrument.name, instrument.symbol, instrument.isin ?? ""].contains { $0.localizedCaseInsensitiveContains(wanted) }
            }.map(\.id))
        return library.transactions.filter { transaction in
            guard filter.allows(transaction.kind), account == nil || transaction.accountID == account else { return false }
            return wanted.isEmpty || transaction.instrumentID.map(found.contains) ?? false
                || transaction.note.localizedCaseInsensitiveContains(wanted) || transaction.kind.title.localizedCaseInsensitiveContains(wanted)
        }
    }
}
