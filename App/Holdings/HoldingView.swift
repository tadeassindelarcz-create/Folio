import FolioCore
import SwiftUI

/// Everything about one investment.
struct HoldingView: View {
    @Environment(AppState.self) private var state
    var id: UUID

    var body: some View {
        let portfolio = state.workspace.portfolio
        if let holding = (portfolio.holdings + portfolio.closed).first(where: { $0.id == id }) {
            HoldingPage(holding: holding, currency: portfolio.baseCurrency)
        } else {
            ContentUnavailableView("This investment is gone", systemImage: "square.stack.3d.up.slash", description: Text("Its transactions were deleted."))
        }
    }
}

private struct HoldingPage: View {
    @Environment(AppState.self) private var state
    var holding: Holding
    var currency: String
    @AppStorage("holdingRange") private var range = ChartRange.year

    private var instrument: Instrument { holding.instrument }

    var body: some View {
        let transactions = state.workspace.library.transactions.filter { $0.instrumentID == holding.id }
        Page {
            if holding.position.missingUnits > 0 {
                Banner(
                    symbol: "clock.arrow.circlepath", title: "Some history is missing",
                    message: "You sold \(Format.quantity(holding.position.missingUnits)) more than Folio knows you bought. Import earlier statements to see the full result."
                ) { Button("Import…") { state.chooseFiles() } }
            }
            HStack(alignment: .bottom, spacing: 16) {
                heading
                Spacer(minLength: 0)
                RangePicker(range: $range)
            }
            PriceChart(holding: holding, transactions: transactions, range: range).frame(height: 260).card()
            figures
            TransactionTable(transactions: transactions, showsInstrument: false).frame(height: min(420, 70 + CGFloat(transactions.count) * 30)).card(padding: 0)
        }
        .navigationTitle(instrument.name)
        .navigationSubtitle([instrument.symbol, instrument.assetClass.title, instrument.exchange ?? "", instrument.isin ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
        .toolbar {
            ToolbarItemGroup {
                Button("Edit", systemImage: "slider.horizontal.3") { state.sheet = .instrument(instrument) }
                    .help("Change the name, type or price source")
                Button("Add Transaction", systemImage: "plus.square.on.square") { state.addTransaction(instrument) }
                    .help("Add a transaction for \(instrument.name)")
            }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Price")
                if let note = holding.priceSource.note { Text("(\(note))") }
            }
            .font(.headline).foregroundStyle(.secondary)
            Text(holding.price.map { Format.price($0, holding.priceCurrency) } ?? "No price")
                .font(.system(size: 40, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText(value: holding.price ?? 0))
                .animation(.snappy(duration: 0.3), value: holding.price)
            HStack(spacing: 5) {
                ChangeText(ratio: holding.dayChangeRatio, currency: currency)
                if holding.dayChangeRatio != nil { Text("today").foregroundStyle(.secondary) }
                if let date = holding.priceDate {
                    Text("· \(date.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
    }

    private var figures: some View {
        let position = holding.position
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
            StatTile(title: "Value", value: holding.value, currency: currency) {
                QuantityText(quantity: position.quantity, symbol: instrument.symbol)
            }
            StatTile(
                title: "Unrealised gain", help: "What it is worth now, compared with what you paid for it.", value: holding.unrealizedGain,
                currency: currency, signed: true
            ) { ChangeText(ratio: holding.unrealizedRatio, currency: currency) }
            StatTile(
                title: "Average price", help: "What you paid per unit, without fees. The gain counts fees and the exchange rate of each day too.",
                value: position.averagePrice, currency: position.priceCurrency
            ) {
                HStack(spacing: 4) {
                    MoneyText(position.cost, currency)
                    Text(position.isCostEstimated ? "in all, partly estimated" : "in all")
                }
            }
            StatTile(title: "Realised gain", value: position.realizedGain, currency: currency, signed: true) { Text("from sales") }
            StatTile(title: "Income", value: position.income, currency: currency, signed: true) { Text("after tax") }
        }
    }
}

struct QuantityText: View {
    var quantity: Decimal
    var symbol: String
    @Environment(\.hidesAmounts) private var hidesAmounts

    var body: some View { Text("\(hidesAmounts ? Format.hidden : Format.quantity(quantity)) \(symbol)") }
}
