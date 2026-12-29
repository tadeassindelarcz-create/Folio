import FolioCore
import SwiftUI

/// Adds a transaction by hand or changes one.
struct TransactionEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TransactionDraft
    /// Used when there is no account yet, or when the user wants another one.
    @State private var newAccount: Account
    @State private var suggestion: Suggestion?
    /// False until the price service has said which currency a new listing trades in.
    @State private var knowsCurrency = true
    @State private var lastAdded: String?

    private struct Suggestion: Equatable {
        var price: Decimal
        var isNow: Bool
    }

    /// What a suggested price depends on.
    private struct Moment: Equatable {
        var symbol: String?
        var day: Day
    }

    init(draft: TransactionDraft) {
        let account = Account(name: "", kind: .brokerage, currency: draft.currency)
        var draft = draft
        if draft.accountID == nil { draft.accountID = account.id }
        _draft = State(initialValue: draft)
        _newAccount = State(initialValue: account)
    }

    private var library: Library { state.workspace.library }
    /// Money in or out of an account whose cash does not follow its transactions.
    private var movesCashOnPaper: Bool {
        !draft.needsInstrument && library.account(draft.accountID)?.cashPolicy != .followsTransactions
    }
    private var isNewInstrument: Bool { draft.instrument.map { library.instrument($0.id) == nil } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    kindPicker
                    if draft.needsInstrument { investment }
                }
                if draft.instrument != nil || !draft.needsInstrument {
                    Section { amounts }
                    Section {
                        DatePicker("Date", selection: day, in: ...Date(), displayedComponents: .date)
                        accountPicker
                        TextField("Note", text: $draft.note, prompt: Text("Optional"))
                    } footer: {
                        if movesCashOnPaper {
                            Text("The cash of this account is the balance you entered, so this does not change it. You can switch that on the account's page.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            footer
        }
        .frame(width: 520, height: 600)
        .task(id: Moment(symbol: draft.instrument?.quoteSymbol, day: Day(draft.date))) { await suggestPrice() }
        .onChange(of: draft.kind) { if !draft.needsInstrument { useAccountCurrency() } }
        .onChange(of: draft.accountID) { if !draft.needsInstrument { useAccountCurrency() } }
    }

    // MARK: Fields

    private var kindPicker: some View {
        Picker("Type", selection: $draft.kind) {
            kinds([.buy, .sell])
            kinds([.dividend, .interest, .reward])
            kinds([.deposit, .withdrawal, .fee, .tax])
            kinds([.transferIn, .transferOut, .split])
        }
        .accessibilityIdentifier("transaction-kind")
    }

    private func kinds(_ kinds: [Transaction.Kind]) -> some View {
        Section { ForEach(kinds, id: \.self) { Text($0.title).tag($0) } }
    }

    @ViewBuilder private var investment: some View {
        if let instrument = draft.instrument {
            LabeledContent("Investment") {
                HStack(spacing: 8) {
                    AssetBadge(assetClass: instrument.assetClass)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(instrument.name).foregroundStyle(.primary).lineLimit(1)
                        if !instrument.symbol.isEmpty { Text(instrument.symbol).font(.callout) }
                    }
                    Button("Change") { draft.instrument = nil }
                }
            }
        } else {
            InstrumentPicker { pick($0) }
        }
    }

    @ViewBuilder private var amounts: some View {
        switch draft.shape {
        case .trade:
            AmountField(title: "Quantity", value: $draft.quantity).accessibilityIdentifier("quantity")
            priceFields(title: "Price per unit")
            Toggle("Paid in another currency", isOn: paysInAnother)
            if draft.isPaidInAnotherCurrency {
                AmountField(title: draft.kind == .buy ? "Paid in all, before the fee" : "Received in all, before the fee", value: $draft.amount, code: draft.currency)
                CurrencyPicker(title: "Paid in", code: $draft.currency)
            }
            AmountField(title: "Fee", value: $draft.fee, code: draft.currency)
            if draft.kind == .sell || draft.tax != nil { AmountField(title: "Tax", value: $draft.tax, code: draft.currency) }
        case .units:
            AmountField(title: "Quantity", value: $draft.quantity).accessibilityIdentifier("quantity")
            if draft.kind != .transferOut {
                priceFields(title: draft.kind == .transferIn ? "Price you once paid per unit" : "Price per unit on that day")
            }
        case .money:
            AmountField(title: draft.kind == .dividend || draft.kind == .interest ? "Amount before tax" : "Amount", value: $draft.amount, code: draft.currency)
                .accessibilityIdentifier("amount")
            CurrencyPicker(title: "Currency", code: $draft.currency)
            if draft.kind == .dividend || draft.kind == .interest { AmountField(title: "Tax", value: $draft.tax, code: draft.currency) }
        case .split:
            AmountField(title: "New shares for each old share", value: $draft.splitRatio)
        }
    }

    @ViewBuilder private func priceFields(title: String) -> some View {
        AmountField(title: title, value: $draft.price, code: draft.priceCurrency).accessibilityIdentifier("price")
        if let suggestion, draft.price != suggestion.price {
            LabeledContent(suggestion.isNow ? "Price now" : "Closing price on that day") {
                Button("Use \(Format.price(suggestion.price.doubleValue, draft.priceCurrency))") { draft.price = suggestion.price }
            }
        }
        if !knowsCurrency {
            CurrencyPicker(title: "Price currency", code: priceCurrency)
        }
    }

    @ViewBuilder private var accountPicker: some View {
        Picker("Account", selection: $draft.accountID) {
            ForEach(library.accounts.filter { !draft.needsInstrument || $0.kind.holdsInvestments || $0.id == draft.accountID }) {
                Text($0.name).tag(UUID?.some($0.id))
            }
            Divider()
            Text("New account…").tag(UUID?.some(newAccount.id))
        }
        if draft.accountID == newAccount.id {
            TextField("Account name", text: $newAccount.name, prompt: Text("My investments")).accessibilityIdentifier("account-name")
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let total = draft.total, draft.problem == nil {
                    HStack(spacing: 4) {
                        Text("Total").foregroundStyle(.secondary)
                        Text(Format.money(total, draft.currency)).fontWeight(.semibold).monospacedDigit()
                    }
                } else if let problem = draft.problem {
                    Text(problem).foregroundStyle(.secondary)
                }
                if let lastAdded { Text("Added \(lastAdded).").foregroundStyle(.secondary) }
            }
            .font(.callout)
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            if draft.isNew {
                Button("Add Another") { if save() { startOver() } }
                    .disabled(draft.problem != nil)
                    .help("Save this one and enter the next")
            }
            Button(draft.isNew ? "Add" : "Save") { if save() { dismiss() } }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.problem != nil)
                .accessibilityIdentifier("save")
        }
        .padding(16)
    }

    // MARK: Bindings

    /// A picked day has no time, so it becomes midday. The day that was there keeps its time.
    private var day: Binding<Date> {
        Binding(
            get: { draft.date },
            set: { if !Calendar.current.isDate($0, inSameDayAs: draft.date) { draft.date = PickedDate.moment(for: $0) } })
    }

    private var paysInAnother: Binding<Bool> {
        Binding(
            get: { draft.isPaidInAnotherCurrency },
            set: { isOn in
                let account = library.account(draft.accountID)?.currency ?? state.workspace.baseCurrency
                draft.amount = nil
                draft.currency = isOn ? [account, state.workspace.baseCurrency, "EUR", "USD"].first { $0 != draft.priceCurrency }! : draft.priceCurrency
            })
    }

    private var priceCurrency: Binding<String> { Binding(get: { draft.priceCurrency }, set: { usePriceCurrency($0) }) }

    // MARK: Actions

    private func pick(_ instrument: Instrument) {
        draft.instrument = instrument
        draft.priceCurrency = instrument.currency
        draft.currency = instrument.currency
        if newAccount.name.isEmpty { newAccount.kind = instrument.assetClass == .crypto ? .crypto : .brokerage }
        knowsCurrency = true
    }

    private func useAccountCurrency() {
        if let account = library.account(draft.accountID) { draft.currency = account.currency }
    }

    /// Moves a new investment, and what is paid for it, to the currency that it trades in.
    private func usePriceCurrency(_ code: String) {
        if !draft.isPaidInAnotherCurrency { draft.currency = code }
        draft.priceCurrency = code
        if isNewInstrument { draft.instrument?.currency = code }
    }

    /// Offers the price of the chosen day, so that it does not have to be looked up elsewhere.
    private func suggestPrice() async {
        suggestion = nil
        guard draft.shape == .trade || draft.kind == .reward, let instrument = draft.instrument, let symbol = instrument.quoteSymbol else { return }
        let workspace = state.workspace
        let day = Day(draft.date)
        let isToday = day == Day(Date())

        if let history = workspace.prices.histories[symbol], history.currency == draft.priceCurrency {
            if isToday, let quote = workspace.prices.quotes[symbol] {
                suggestion = Suggestion(price: Decimal(measured: quote.price), isNow: true)
                return
            }
            if let first = history.closes.first, first.day <= day, let price = history.close(onOrBefore: day) {
                suggestion = Suggestion(price: Decimal(measured: price), isNow: false)
                return
            }
        }
        guard !workspace.isSample else { return }
        do {
            let listing = try await workspace.client.listing(symbol, since: day)
            guard !Task.isCancelled, draft.instrument?.id == instrument.id else { return }
            if isNewInstrument { usePriceCurrency(listing.quote.currency) }
            knowsCurrency = true
            guard draft.priceCurrency == listing.quote.currency else { return }
            let price = isToday ? listing.quote.price : listing.history.close(onOrBefore: day)
            suggestion = price.map { Suggestion(price: Decimal(measured: $0), isNow: isToday) }
        } catch {
            // Without an answer the user says which currency the price is in.
            if !Task.isCancelled, isNewInstrument { knowsCurrency = false }
        }
    }

    private func save() -> Bool {
        guard let transaction = draft.transaction() else { return false }
        var account = newAccount
        account.name = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if account.name.isEmpty { account.name = account.kind == .crypto ? "My crypto" : "My investments" }
        account.currency = state.workspace.baseCurrency
        state.edit(draft.isNew ? "Add \(draft.kind.title)" : "Edit Transaction") { library in
            if transaction.accountID == account.id { library.upsert(account) }
            if let instrument = draft.instrument, library.instrument(instrument.id) == nil { library.upsert(instrument) }
            library.upsert(transaction)
            library.pruneInstruments()
        }
        lastAdded = draft.instrument?.name ?? draft.kind.title
        return true
    }

    private func startOver() {
        draft = TransactionDraft(kind: draft.kind, accountID: draft.accountID, currency: state.workspace.baseCurrency, date: draft.date)
        newAccount = Account(name: "", kind: .brokerage, currency: state.workspace.baseCurrency)
    }
}

/// A number with its currency behind it, as a row of a form.
struct AmountField: View {
    var title: String
    @Binding var value: Decimal?
    var code = ""

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                NumberField(title: title, value: $value, prompt: "0")
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 150)
                if !code.isEmpty { Text(code).foregroundStyle(.secondary).frame(minWidth: 32, alignment: .leading) }
            }
        }
    }
}
