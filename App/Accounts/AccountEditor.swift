import FolioCore
import SwiftUI

/// Makes an account or changes one.
struct AccountEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var account: Account
    @State private var balance: Decimal?
    private let isNew: Bool

    init(account: Account?) {
        isNew = account == nil
        _account = State(initialValue: account ?? Account(name: "", kind: .bank, currency: ""))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $account.name, prompt: Text("Main account")).accessibilityIdentifier("account-name")
                Picker("Type", selection: $account.kind) {
                    ForEach(Account.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                TextField("Bank or broker", text: $account.institution, prompt: Text("Optional"))
                CurrencyPicker(title: "Currency", code: $account.currency, others: [state.workspace.baseCurrency])
                if isNew { AmountField(title: "Balance now", value: $balance, code: account.currency).accessibilityIdentifier("amount") }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !isNew {
                    Button("Delete Account…", role: .destructive) {
                        dismiss()
                        state.askToDelete(account)
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") { save() }.keyboardShortcut(.defaultAction).disabled(name.isEmpty)
                    .accessibilityIdentifier("save")
            }
            .padding(16)
        }
        .frame(width: 460, height: isNew ? 350 : 310)
        .onAppear { if account.currency.isEmpty { account.currency = state.workspace.baseCurrency } }
    }

    private var name: String { account.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        var result = account
        result.name = name
        result.institution = result.institution.trimmingCharacters(in: .whitespacesAndNewlines)
        // A bank account has no transactions in Folio, so its cash can only be what was entered.
        if !result.kind.holdsInvestments { result.cashPolicy = .enteredBalances }
        state.edit(isNew ? "Add Account" : "Edit Account") { library in
            library.upsert(result)
            if let balance { library.upsert(BalanceEntry(accountID: result.id, date: Date(), amount: balance, currency: result.currency)) }
        }
        if isNew { state.go(to: .account(result.id)) }
        dismiss()
    }
}
