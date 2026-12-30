import FolioCore
import SwiftUI

struct HoldingsView: View {
    @Environment(AppState.self) private var state
    @State private var selection: UUID?
    @State private var order = [KeyPathComparator(\HoldingRow.value, order: .reverse)]
    @State private var search = ""
    @State private var kind: AssetClass?
    @State private var showsSold = false
    @SceneStorage("holdingColumns") private var columns: TableColumnCustomization<HoldingRow>

    var body: some View {
        let portfolio = state.workspace.portfolio
        let open = rows(portfolio.holdings, portfolio)
        let sold = showsSold ? rows(portfolio.closed, portfolio) : []
        VStack(spacing: 0) {
            filters(portfolio)
            Divider()
            table(open, sold, portfolio.baseCurrency)
        }
        .navigationTitle("Holdings")
        .navigationSubtitle(Format.count(portfolio.holdings.count, "investment", "investments"))
        .searchable(text: $search, prompt: "Name, ticker or ISIN")
    }

    private func filters(_ portfolio: Portfolio) -> some View {
        HStack(spacing: 12) {
            Picker("Type", selection: $kind) {
                Text("All").tag(AssetClass?.none)
                ForEach(AssetClass.allCases, id: \.self) { Text($0.pluralTitle).tag(AssetClass?.some($0)) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Toggle("Show sold", isOn: $showsSold).disabled(portfolio.closed.isEmpty)
            Spacer()
            if !portfolio.unpriced.isEmpty {
                Label("Not counted, no price: \(portfolio.unpriced.formatted())", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func table(_ open: [HoldingRow], _ sold: [HoldingRow], _ currency: String) -> some View {
        Table(of: HoldingRow.self, selection: $selection, sortOrder: $order, columnCustomization: $columns) {
            TableColumn("Investment", value: \.name) { NameCell(row: $0) }
                .width(min: 160, ideal: 220)
                .customizationID("name").disabledCustomizationBehavior(.visibility)
            TableColumn("30 days", value: \.trendRatio) { TrendCell(row: $0) }
                .width(min: 60, ideal: 80, max: 140)
                .customizationID("trend")
            TableColumn("Price", value: \.price) { PriceCell(row: $0) }
                .width(min: 80, ideal: 100)
                .customizationID("price")
            TableColumn("Today", value: \.dayRatio) { ChangeCell(amount: $0.holding.dayChange, ratio: $0.holding.dayChangeRatio, currency: currency) }
                .width(min: 80, ideal: 100)
                .customizationID("today")
            TableColumn("Value", value: \.value) { AmountCell(value: $0.holding.value, currency: currency, isStrong: true) }
                .width(min: 90, ideal: 110)
                .customizationID("value")
            TableColumn("Gain", value: \.gain) { ChangeCell(amount: $0.shownGain, ratio: $0.shownRatio, currency: currency) }
                .width(min: 90, ideal: 110)
                .customizationID("gain")
            TableColumn("Quantity", value: \.quantity) { QuantityCell(quantity: $0.holding.position.quantity) }
                .width(min: 70, ideal: 90)
                .customizationID("quantity")
            TableColumn("Share", value: \.share) { ShareCell(share: $0.share) }
                .width(min: 60, ideal: 80, max: 140)
                .customizationID("share")
        } rows: {
            ForEach(open) { TableRow($0) }
            if !sold.isEmpty {
                Section("Sold") { ForEach(sold) { TableRow($0) } }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let instrument = state.workspace.library.instrument(id) {
                Button("Show Details") { state.show(id) }
                Divider()
                Button("Add Transaction…") { state.addTransaction(instrument) }
                Button("Edit Investment…") { state.sheet = .instrument(instrument) }
            }
        } primaryAction: { ids in
            if let id = ids.first { state.show(id) }
        }
        .overlay {
            if open.isEmpty, sold.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView(
                        "No holdings here", systemImage: "square.stack.3d.up", description: Text("Add an investment or import a statement."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
    }

    private func rows(_ holdings: [Holding], _ portfolio: Portfolio) -> [HoldingRow] {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        return holdings.filter { holding in
            let instrument = holding.instrument
            guard kind == nil || instrument.assetClass == kind else { return false }
            return wanted.isEmpty || [instrument.name, instrument.symbol, instrument.isin ?? ""].contains { $0.localizedCaseInsensitiveContains(wanted) }
        }
        .map { holding in
            HoldingRow(
                holding: holding, share: portfolio.investments > 0 ? (holding.value ?? 0) / portfolio.investments : 0,
                trend: state.workspace.pricePoints(holding.instrument, .month).map(\.price), isSold: holding.position.quantity <= 0)
        }
        .sorted(using: order)
    }
}

/// A holding with the values that the table sorts by.
struct HoldingRow: Identifiable {
    var holding: Holding
    var share: Double
    var trend: [Double]
    var isSold: Bool

    var id: UUID { holding.id }
    var name: String { holding.instrument.name }
    var price: Double { holding.price ?? 0 }
    var dayRatio: Double { holding.dayChangeRatio ?? 0 }
    var trendRatio: Double {
        guard let first = trend.first, let last = trend.last, first > 0 else { return 0 }
        return last / first - 1
    }
    var quantity: Double { holding.position.quantity.doubleValue }
    var value: Double { holding.value ?? 0 }
    var gain: Double { shownGain ?? 0 }
    /// What is sold has a final result. What is held has an open one.
    var shownGain: Double? { isSold ? holding.position.realizedGain : holding.unrealizedGain }
    var shownRatio: Double? { isSold ? nil : holding.unrealizedRatio }
}

private struct NameCell: View {
    var row: HoldingRow

    var body: some View {
        HStack(spacing: 10) {
            AssetBadge(assetClass: row.holding.instrument.assetClass)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).fontWeight(.medium).lineLimit(1)
                Text([row.holding.instrument.symbol, row.holding.instrument.assetClass.title].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct TrendCell: View {
    var row: HoldingRow

    var body: some View {
        Sparkline(values: row.trend).frame(height: 28)
            .help(row.trend.count > 1 ? "\(Format.percent(row.trendRatio)) in the last month" : "No price history yet")
    }
}

private struct PriceCell: View {
    var row: HoldingRow

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(row.holding.price.map { Format.price($0, row.holding.priceCurrency) } ?? "–").monospacedDigit()
            if let note = row.holding.priceSource.note { Text(note).font(.callout).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

extension Holding.PriceSource {
    /// Said next to a price that is not live.
    var note: String? {
        switch self {
        case .live, .none: nil
        case .close: "last close"
        case .manual: "by hand"
        case .lastTrade: "last trade"
        }
    }
}

struct ChangeCell: View {
    var amount: Double?
    var ratio: Double?
    var currency: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            if let amount { MoneyText(amount, currency, signed: true) } else { Text("–").foregroundStyle(.secondary) }
            if let ratio { Text(Format.percent(ratio)).font(.callout) }
        }
        .monospacedDigit()
        .foregroundStyle(ChangeText.color(amount ?? 0))
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct AmountCell: View {
    var value: Double?
    var currency: String
    var isStrong = false

    var body: some View {
        MoneyText(value, currency).monospacedDigit().fontWeight(isStrong ? .medium : .regular)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct QuantityCell: View {
    var quantity: Decimal
    @Environment(\.hidesAmounts) private var hidesAmounts

    var body: some View {
        Text(quantity == 0 ? "–" : hidesAmounts ? Format.hidden : Format.quantity(quantity)).monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct ShareCell: View {
    var share: Double

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(Format.percent(share, signed: false, digits: 1)).monospacedDigit()
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.chartLine.opacity(0.15))
                    Capsule().fill(Color.chartLine).frame(width: max(2, geometry.size.width * min(share, 1)))
                }
            }
            .frame(height: 4)
        }
        .accessibilityElement(children: .combine)
    }
}
