import FolioCore
import SwiftUI

/// Records how much money is in an account on a day.
struct BalanceEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    private let entry: BalanceEntry?
    @State private var accountID: UUID?
    @State private var newAccount = Account(name: "", kind: .bank, currency: "")
    @State private var amount: Decimal?
    @State private var currency: String
    @State private var date: Date
    @State private var pocket: String

    init(entry: BalanceEntry?, account: UUID?) {
        self.entry = entry
        _accountID = State(initialValue: entry?.accountID ?? account)
        _amount = State(initialValue: entry?.amount)
        _currency = State(initialValue: entry?.currency ?? "")
        _date = State(initialValue: entry?.date ?? Date())
        _pocket = State(initialValue: entry?.pocket ?? "")
    }

    private var library: Library { state.workspace.library }
    private var isNewAccount: Bool { accountID == newAccount.id }

    /// Sub-accounts that a statement brought along, such as savings within Revolut.
    private var pockets: [String] {
        Set(library.balances.filter { $0.accountID == accountID && !$0.pocket.isEmpty }.map(\.pocket)).sorted()
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Account", selection: $accountID) {
                    ForEach(library.accounts) { Text($0.name).tag(UUID?.some($0.id)) }
                    if entry == nil {
                        Divider()
                        Text("New account…").tag(UUID?.some(newAccount.id))
                    }
                }
                if isNewAccount {
                    TextField("Name", text: $newAccount.name, prompt: Text("Main account")).accessibilityIdentifier("account-name")
                    Picker("Type", selection: $newAccount.kind) {
                        ForEach(Account.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                if !pockets.isEmpty {
                    Picker("Part", selection: $pocket) {
                        Text("Main").tag("")
                        ForEach(pockets, id: \.self) { Text($0).tag($0) }
                    }
                }
                AmountField(title: "Balance", value: $amount, code: currency).accessibilityIdentifier("amount")
                CurrencyPicker(title: "Currency", code: $currency, others: [state.workspace.baseCurrency])
                DatePicker("On", selection: $date, in: ...Date(), displayedComponents: .date)
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(entry == nil ? "Add" : "Save") { save() }
                    .keyboardShortcut(.defaultAction).disabled(amount == nil || accountID == nil)
                    .accessibilityIdentifier("save")
            }
            .padding(16)
        }
        .frame(width: 460, height: 390)
        .onAppear(perform: fillIn)
        .onChange(of: accountID) { useAccount() }
    }

    private func fillIn() {
        guard entry == nil else { return }
        if library.account(accountID) == nil {
            // Money is usually in a bank account. Without one, a new account is what is needed.
            accountID = library.accounts.first { !$0.kind.holdsInvestments }?.id ?? newAccount.id
        }
        useAccount()
    }

    private func useAccount() {
        guard entry == nil else { return }
        // The last balance says best which currency is meant.
        let last = library.balances.filter { $0.accountID == accountID }.max { $0.date < $1.date }
        currency = last?.currency ?? library.account(accountID)?.currency ?? state.workspace.baseCurrency
        pocket = last?.pocket ?? ""
    }

    private func save() {
        guard let amount, let accountID else { return }
        var result = entry ?? BalanceEntry(accountID: accountID, date: date, amount: amount, currency: currency)
        if entry == nil || !Calendar.current.isDate(date, inSameDayAs: result.date) { result.date = PickedDate.moment(for: date) }
        result.accountID = accountID
        result.amount = amount
        result.currency = currency
        result.pocket = pocket
        var account = newAccount
        account.name = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if account.name.isEmpty { account.name = account.kind.title }
        account.currency = currency
        state.edit(entry == nil ? "Add Balance" : "Edit Balance") { library in
            if accountID == account.id { library.upsert(account) }
            library.upsert(result)
        }
        dismiss()
    }
}
