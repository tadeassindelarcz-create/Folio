import FolioCore
import SwiftUI

/// Searches the price service while the user types.
@MainActor @Observable
final class SymbolSearch {
    var text = ""
    private(set) var results: [SearchResult] = []
    private(set) var isSearching = false
    private(set) var problem: String?

    var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Waits for a pause in typing first. Pass nil to work without the network.
    func run(_ client: MarketClient?) async {
        guard query.count > 1, let client else {
            (results, problem, isSearching) = ([], nil, false)
            return
        }
        isSearching = true
        do {
            try await Task.sleep(for: .milliseconds(300))
            let found = try await client.search(query)
            try Task.checkCancellation()
            (results, problem, isSearching) = (found, nil, false)
        } catch {
            // A newer search has taken over, and it reports for itself.
            if Task.isCancelled { return }
            (results, problem, isSearching) = ([], error.localizedDescription, false)
        }
    }
}

/// One line in a list of search results.
struct InstrumentRow: View {
    var assetClass: AssetClass
    var name: String
    var detail: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                AssetBadge(assetClass: assetClass)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).lineLimit(1)
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(assetClass.title).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Finds an investment: one that is already in Folio, a coin, or anything the price service knows.
struct InstrumentPicker: View {
    @Environment(AppState.self) private var state
    var onPick: (Instrument) -> Void

    @State private var search = SymbolSearch()
    @State private var isAddingByHand = false
    @State private var assetClass = AssetClass.fund
    @State private var currency = ""
    @FocusState private var isFocused: Bool

    private struct Choice: Identifiable {
        /// Stays the same while the list is rebuilt, so that rows do not flash.
        var id: String
        var instrument: Instrument

        init(_ instrument: Instrument) {
            self.instrument = instrument
            id = instrument.quoteSymbol ?? instrument.id.uuidString
        }

        var detail: String { [instrument.symbol, instrument.exchange ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    var body: some View {
        let choices = choices
        TextField("Investment", text: $search.text, prompt: Text("Name, ticker or ISIN"))
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onSubmit { if let first = choices.first { onPick(first.instrument) } }
            .task(id: search.text) { await search.run(state.workspace.isSample ? nil : state.workspace.client) }
            .accessibilityIdentifier("investment-search")
        ForEach(choices) { choice in
            InstrumentRow(assetClass: choice.instrument.assetClass, name: choice.instrument.name, detail: choice.detail) {
                onPick(choice.instrument)
            }
        }
        if search.isSearching {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Searching…").foregroundStyle(.secondary)
            }
        } else if let problem = search.problem {
            Label(problem, systemImage: "wifi.slash").foregroundStyle(.secondary)
        } else if choices.isEmpty, search.query.count > 1 {
            Text("Nothing found for “\(search.query)”.").foregroundStyle(.secondary)
        }
        if !search.query.isEmpty { byHand }
    }

    /// For funds and pensions that no price service covers.
    @ViewBuilder private var byHand: some View {
        if isAddingByHand {
            Picker("Type", selection: $assetClass) {
                ForEach(AssetClass.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            CurrencyPicker(title: "Price currency", code: $currency, others: [state.workspace.baseCurrency])
            Button("Add “\(search.query)”") {
                onPick(Instrument(assetClass: assetClass, symbol: "", name: search.query, currency: currency, isPricedByHand: true))
            }
        } else {
            Button("Add “\(search.query)” without a live price…") {
                currency = state.workspace.baseCurrency
                isAddingByHand = true
            }
            .buttonStyle(.link)
        }
    }

    private var choices: [Choice] {
        let library = state.workspace.library
        let query = search.query
        guard !query.isEmpty else { return recent(library).map(Choice.init) }

        let known = library.instruments.filter { instrument in
            [instrument.name, instrument.symbol, instrument.isin ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }
        var choices = known.prefix(5).map(Choice.init)
        var symbols = Set(known.compactMap(\.quoteSymbol))
        for coin in CryptoDirectory.search(query).prefix(4) where symbols.insert(coin.quoteSymbol).inserted {
            choices.append(
                Choice(Instrument(assetClass: .crypto, symbol: coin.symbol, name: coin.name, currency: "USD", quoteSymbol: coin.quoteSymbol)))
        }
        for result in search.results where symbols.insert(result.quoteSymbol).inserted {
            let existing = library.instruments.first { $0.quoteSymbol == result.quoteSymbol }
            choices.append(Choice(existing ?? Instrument(result)))
        }
        return choices
    }

    /// What was bought last is likely to be bought again.
    private func recent(_ library: Library) -> [Instrument] {
        var seen: Set<UUID> = []
        let ids = library.transactions.sorted { $0.date > $1.date }.compactMap(\.instrumentID).filter { seen.insert($0).inserted }
        return ids.prefix(5).compactMap { library.instrument($0) }
    }
}
