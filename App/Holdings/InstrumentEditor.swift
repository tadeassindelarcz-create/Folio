import FolioCore
import SwiftUI

/// Changes what an investment is called and where its price comes from.
struct InstrumentEditor: View {
    enum Source: Hashable { case market, byHand }

    struct PriceLine: Identifiable {
        var id = UUID()
        var date: Date
        var price: Decimal?
    }

    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var instrument: Instrument
    @State private var source: Source
    @State private var lines: [PriceLine]
    @State private var search = SymbolSearch()
    @State private var isSearching: Bool

    init(instrument: Instrument) {
        _instrument = State(initialValue: instrument)
        _source = State(initialValue: instrument.quoteSymbol == nil && !instrument.manualPrices.isEmpty ? .byHand : .market)
        _lines = State(
            initialValue: instrument.manualPrices.sorted { $0.date > $1.date }.map { PriceLine(date: $0.date, price: $0.price) })
        _isSearching = State(initialValue: instrument.quoteSymbol == nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $instrument.name)
                    TextField("Ticker", text: $instrument.symbol)
                    Picker("Type", selection: $instrument.assetClass) {
                        ForEach(AssetClass.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField("ISIN", text: isin, prompt: Text("Optional"))
                }
                Section {
                    Picker("Price", selection: $source) {
                        Text("From the market").tag(Source.market)
                        Text("Entered by hand").tag(Source.byHand)
                    }
                    if source == .market { market } else { byHand }
                } footer: {
                    if source == .byHand {
                        Text("For pensions and funds that no price service covers. Enter a new price whenever you get one.").foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(!canSave)
            }
            .padding(16)
        }
        .frame(width: 520, height: 560)
    }

    // MARK: Market price

    @ViewBuilder private var market: some View {
        if let symbol = instrument.quoteSymbol {
            LabeledContent("Listing") {
                HStack(spacing: 8) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(symbol).foregroundStyle(.primary).monospaced()
                        if let exchange = instrument.exchange { Text(exchange).font(.callout) }
                    }
                    if !isSearching { Button("Change") { isSearching = true } }
                }
            }
        }
        if isSearching {
            TextField("Find listing", text: $search.text, prompt: Text("Name, ticker or ISIN"))
                .onAppear { if search.text.isEmpty { search.text = instrument.isin ?? (instrument.symbol.isEmpty ? instrument.name : instrument.symbol) } }
                .task(id: search.text) { await search.run(state.workspace.isSample ? nil : state.workspace.client) }
            ForEach(search.results) { result in
                InstrumentRow(assetClass: result.assetClass, name: result.name, detail: "\(result.quoteSymbol) · \(result.exchange)") { use(result) }
            }
            if search.isSearching {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Searching…").foregroundStyle(.secondary)
                }
            } else if let problem = search.problem {
                Label(problem, systemImage: "wifi.slash").foregroundStyle(.secondary)
            } else if state.workspace.isSample {
                Text("The search is off while the sample is open.").foregroundStyle(.secondary)
            } else if search.results.isEmpty, search.query.count > 1 {
                Text("Nothing found for “\(search.query)”.").foregroundStyle(.secondary)
            }
        }
    }

    private func use(_ result: SearchResult) {
        instrument.quoteSymbol = result.quoteSymbol
        instrument.exchange = result.exchange.isEmpty ? nil : result.exchange
        isSearching = false
    }

    // MARK: Prices by hand

    @ViewBuilder private var byHand: some View {
        CurrencyPicker(title: "Currency", code: $instrument.currency)
        ForEach($lines) { $line in
            HStack(spacing: 10) {
                DatePicker("Date", selection: $line.date, in: ...Date(), displayedComponents: .date).labelsHidden()
                Spacer()
                NumberField(title: "Price", value: $line.price, prompt: "Price")
                    .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 130)
                Text(instrument.currency).foregroundStyle(.secondary)
                Button("Remove", systemImage: "minus.circle") { lines.removeAll { $0.id == line.id } }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        }
        Button("Add Price", systemImage: "plus") { lines.insert(PriceLine(date: Date()), at: 0) }
            .onAppear { if lines.isEmpty { lines = [PriceLine(date: Date())] } }
    }

    // MARK: Saving

    private var isin: Binding<String> {
        Binding(
            get: { instrument.isin ?? "" },
            set: { text in
                let code = text.trimmingCharacters(in: .whitespaces).uppercased()
                instrument.isin = code.isEmpty ? nil : code
            })
    }

    private var canSave: Bool {
        guard !instrument.name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return source == .market || (lines.contains { $0.price != nil } && lines.allSatisfy { ($0.price ?? 0) >= 0 })
    }

    private func save() {
        var result = instrument
        result.name = result.name.trimmingCharacters(in: .whitespaces)
        result.symbol = result.symbol.trimmingCharacters(in: .whitespaces)
        if source == .byHand {
            result.quoteSymbol = nil
            result.exchange = nil
            result.manualPrices = lines.compactMap { line in
                line.price.map { Instrument.ManualPrice(date: PickedDate.moment(for: line.date), price: $0) }
            }.sorted { $0.date < $1.date }
        } else {
            result.manualPrices = []
        }
        state.edit("Edit Investment") { $0.upsert(result) }
        dismiss()
    }
}
