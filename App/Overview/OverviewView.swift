import FolioCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppState.self) private var state
    @AppStorage("overviewRange") private var range = ChartRange.year
    @AppStorage("overviewMeasure") private var measure = ValueChart.Measure.netWorth
    @State private var showsTable = false

    var body: some View {
        let workspace = state.workspace
        let portfolio = workspace.portfolio
        let points = workspace.points(range)
        Page {
            Banners()
            Headline(portfolio: portfolio, points: points, measure: measure, range: range)
            HStack(spacing: 12) {
                Picker("Shown", selection: $measure) {
                    ForEach(ValueChart.Measure.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
                RangePicker(range: $range)
                Toggle("Show as table", systemImage: "tablecells", isOn: $showsTable)
                    .toggleStyle(.button).labelStyle(.iconOnly)
                    .help("Show the chart's numbers as a table")
            }
            Group {
                if showsTable {
                    HistoryTable(points: points, currency: portfolio.baseCurrency)
                } else {
                    ValueChart(points: points, measure: measure, range: range, currency: portfolio.baseCurrency).equatable()
                }
            }
            .frame(height: 280)
            .card()
            Figures(portfolio: portfolio)
            HStack(alignment: .top, spacing: 16) {
                AllocationCard(portfolio: portfolio)
                MoversCard(portfolio: portfolio)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .navigationTitle("Overview")
    }
}

/// The number that the page is about, and how it moved.
private struct Headline: View {
    var portfolio: Portfolio
    var points: [HistoryPoint]
    var measure: ValueChart.Measure
    var range: ChartRange

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(measure.title).font(.headline).foregroundStyle(.secondary)
            MoneyText(portfolio.isUnknown ? nil : measure == .netWorth ? portfolio.netWorth : portfolio.investments, portfolio.baseCurrency)
                .font(.system(size: 48, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.5)
                .accessibilityIdentifier("headline-value")
            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    ChangeText(amount: portfolio.dayChange, ratio: portfolio.dayChangeRatio, currency: portfolio.baseCurrency)
                    Text("today").foregroundStyle(.secondary)
                }
                .help("Compared with the last closing price. For crypto, with 24 hours ago.")
                if let change {
                    HStack(spacing: 5) {
                        ChangeText(amount: change.amount, ratio: change.ratio, currency: portfolio.baseCurrency)
                        Text(range.phrase).foregroundStyle(.secondary)
                    }
                    .help(
                        measure == .netWorth
                            ? "How much more you have, new deposits included." : "What your investments earned, without the money you added.")
                }
            }
            .font(.callout).lineLimit(1)
            if !portfolio.unpriced.isEmpty {
                Label("Not counted, no price yet: \(portfolio.unpriced.formatted())", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private var change: (amount: Double, ratio: Double?)? {
        guard let first = points.first, let last = points.last, points.count > 1 else { return nil }
        switch measure {
        case .netWorth:
            let amount = last.netWorth - first.netWorth
            return (amount, first.netWorth > 0 && range != .all ? amount / first.netWorth : nil)
        case .investments:
            // The first day of all already contains that day's result.
            let amount = last.gain - (range == .all ? 0 : first.gain)
            let base = range == .all ? last.invested : first.investments
            return (amount, base > 0 ? amount / base : nil)
        }
    }
}

struct RangePicker: View {
    @Binding var range: ChartRange

    var body: some View {
        Picker("Range", selection: $range) {
            ForEach(ChartRange.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityIdentifier("range")
    }
}

/// The figures below the chart.
private struct Figures: View {
    var portfolio: Portfolio

    var body: some View {
        let currency = portfolio.baseCurrency
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
            StatTile(title: "Investments", value: portfolio.investments, currency: currency) {
                Text(Format.count(portfolio.holdings.count, "holding", "holdings"))
            }
            StatTile(title: "Cash", value: portfolio.cash, currency: currency) {
                Text(share(portfolio.cash).map { "\($0) of net worth" } ?? " ")
            }
            StatTile(
                title: "Unrealised gain", help: "What your holdings are worth now, compared with what you paid for them.",
                value: portfolio.unrealizedGain, currency: currency, signed: true
            ) {
                ChangeText(ratio: portfolio.unrealizedRatio, currency: currency)
            }
            StatTile(
                title: "Realised gain", help: "Profit and loss from everything you have sold.", value: portfolio.realizedGain,
                currency: currency, signed: true
            ) { Text("from sales") }
            StatTile(
                title: "Income", help: "Dividends and interest after tax.", value: portfolio.income, currency: currency, signed: true
            ) { Text("dividends, interest") }
        }
    }

    private func share(_ value: Double) -> String? {
        portfolio.netWorth > 0 ? Format.percent(value / portfolio.netWorth, signed: false, digits: 0) : nil
    }
}

/// Things that need the user's attention.
private struct Banners: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let workspace = state.workspace
        if workspace.isSample {
            Banner(symbol: "sparkles", title: "This is sample data", message: "The holdings and their prices are made up. Your own data is untouched.") {
                Button("Close Sample") { state.leaveSample() }.accessibilityIdentifier("close-sample")
            }
        }
        if let problem = workspace.saveProblem {
            Banner(symbol: "externaldrive.badge.exclamationmark", title: "Your changes could not be saved", message: problem) {
                Button("Try Again") { workspace.saveNow() }
            }
        }
        ForEach(workspace.missingSplits.prefix(2)) { split in
            if let instrument = workspace.library.instrument(split.instrumentID) {
                Banner(
                    symbol: "arrow.triangle.branch", title: "\(instrument.name) split its shares",
                    message: "On \(Format.day(split.day.noon)), every share became \(Format.quantity(Decimal(measured: split.ratio))). Your transactions do not show this, so the value may be wrong."
                ) {
                    Button("Ignore") { workspace.ignoreSplit(split) }
                    Button("Add Split") { state.edit("Add Split") { $0.transactions += split.transactions(currency: instrument.currency) } }
                }
            }
        }
        let unmatched = workspace.library.instruments.filter { workspace.unmatched.contains($0.id) }
        if let first = unmatched.first {
            Banner(
                symbol: "questionmark.circle",
                title: unmatched.count == 1 ? "No live price for \(first.name)" : "No live price for \(unmatched.count) investments",
                message: "Folio uses the price of your last trade. Choose the right listing, or enter a price by hand."
            ) {
                Button(unmatched.count == 1 ? "Choose Price…" : "Choose for \(first.symbol.isEmpty ? first.name : first.symbol)…") {
                    state.sheet = .instrument(first)
                }
            }
        }
    }
}
