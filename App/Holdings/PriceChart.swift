import Charts
import FolioCore
import SwiftUI

/// The price of one investment, with the user's own trades on it.
struct PriceChart: View {
    struct Point: Identifiable, Equatable {
        var day: Day
        var price: Double
        var id: Day { day }
    }

    struct Trade: Identifiable, Equatable {
        var id: UUID
        var day: Day
        var price: Double
        var isBuy: Bool
    }

    @Environment(AppState.self) private var state
    var holding: Holding
    var transactions: [Transaction]
    var range: ChartRange

    var body: some View {
        let points = state.workspace.pricePoints(holding.instrument, range).map { Point(day: $0.day, price: $0.price) }
        if !ChartSupport.isAvailable {
            ChartSupport.notice
        } else if points.count > 1 {
            let trades = trades(points)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    LineKey(color: .chartLine, title: "Price")
                    if averagePrice != nil { LineKey(color: .secondary, title: "Your average price", isDashed: true) }
                    if trades.contains(where: \.isBuy) { TradeKey(isBuy: true) }
                    if trades.contains(where: { !$0.isBuy }) { TradeKey(isBuy: false) }
                }
                .font(.callout).imageScale(.small)
                Drawing(
                    workspace: state.workspace, instrument: holding.instrument, currency: holding.priceCurrency, range: range, points: points,
                    trades: trades, averagePrice: averagePrice
                ).equatable()
            }
        } else {
            ContentUnavailableView(
                "No price history", systemImage: "chart.line.uptrend.xyaxis",
                description: Text(
                    holding.instrument.isPricedByHand ? "Prices you enter by hand add up to a chart." : "It appears once the price service has answered."))
        }
    }

    /// The average only fits a chart that is in the same currency.
    private var averagePrice: Double? {
        holding.priceCurrency == holding.position.priceCurrency && holding.position.quantity > 0 ? holding.position.averagePrice : nil
    }

    private func trades(_ points: [Point]) -> [Trade] {
        let history = holding.instrument.quoteSymbol.flatMap { state.workspace.prices.histories[$0] }
        return transactions.compactMap { transaction in
            guard transaction.kind == .buy || transaction.kind == .sell else { return nil }
            let day = Day(transaction.date)
            guard let first = points.first, day >= first.day else { return nil }
            // A trade can be paid in another currency, so the mark sits on the line instead of at its own price.
            let close = points.last { $0.day <= day }?.price
            let own = transaction.price.flatMap { price in
                (transaction.priceCurrency ?? transaction.currency) == holding.priceCurrency ? price.doubleValue : nil
            }
            guard let price = own.map({ history?.adjusted($0, paidOn: day) ?? $0 }) ?? close else { return nil }
            return Trade(id: transaction.id, day: day, price: price, isBuy: transaction.kind == .buy)
        }
    }

    /// The chart without what surrounds it, so that it can stand still while the price moves by less than can be seen.
    private struct Drawing: View, Equatable {
        var workspace: Workspace
        var instrument: Instrument
        var currency: String
        var range: ChartRange
        var points: [Point]
        var trades: [Trade]
        var averagePrice: Double?
        @State private var hovered: Point?

        nonisolated static func == (old: Drawing, new: Drawing) -> Bool {
            guard old.instrument == new.instrument, old.currency == new.currency, old.range == new.range, old.trades == new.trades,
                old.averagePrice == new.averagePrice, old.points.count == new.points.count, old.points.dropLast() == new.points.dropLast(),
                let before = old.points.last, let after = new.points.last
            else { return false }
            return before.day == after.day && ChartScale.looksTheSame(before.price, after.price, after: old.points.dropLast().map(\.price))
        }

        var body: some View {
            let scale = ChartScale.range(points.map(\.price) + trades.map(\.price) + [averagePrice].compactMap { $0 })
            Chart {
                ForEach(points) { point in
                    AreaMark(x: .value("Day", point.day.noon), yStart: .value("Bottom", scale.lowerBound), yEnd: .value("Price", point.price))
                }
                .foregroundStyle(ChartScale.wash)
                ForEach(points) { point in
                    LineMark(x: .value("Day", point.day.noon), y: .value("Price", point.price))
                }
                .foregroundStyle(Color.chartLine)
                .lineStyle(ChartScale.line)
                if let averagePrice {
                    RuleMark(y: .value("Average price", averagePrice))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .annotation(position: .top, alignment: .leading, spacing: 2) {
                            Text(Format.price(averagePrice, currency)).font(.caption).foregroundStyle(Color.secondary).monospacedDigit()
                        }
                }
                ForEach(trades) { trade in
                    PointMark(x: .value("Day", trade.day.noon), y: .value("Price", trade.price))
                        .symbol { TradeMark(isBuy: trade.isBuy) }
                }
                if let hovered { crosshair(hovered) }
            }
            .chartYScale(domain: scale)
            .chartYAxis { ChartScale.amountAxis(isHidden: false, span: scale.upperBound - scale.lowerBound) }
            .chartXAxis { ChartScale.dateAxis(range, days: points.first!.day.distance(to: points.last!.day)) }
            .chartOverlay { proxy in
                HoverReader(proxy: proxy) { day in
                    hovered = day.flatMap { day in points.min { abs($0.day.distance(to: day)) < abs($1.day.distance(to: day)) } }
                }
            }
            .accessibilityLabel("Price of \(instrument.name) over time")
        }

        @ChartContentBuilder
        private func crosshair(_ point: Point) -> some ChartContent {
            RuleMark(x: .value("Day", point.day.noon))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                    Tooltip(
                        workspace: workspace, instrument: instrument, currency: currency, range: range, point: point,
                        trades: trades.filter { $0.day == point.day })
                }
            PointMark(x: .value("Day", point.day.noon), y: .value("Price", point.price)).symbolSize(64).foregroundStyle(Color.chartLine)
        }
    }

    /// Today's price goes on while the chart stands still, so it is looked up here.
    private struct Tooltip: View {
        var workspace: Workspace
        var instrument: Instrument
        var currency: String
        var range: ChartRange
        var point: Point
        var trades: [Trade]

        var body: some View {
            let now = workspace.pricePoints(instrument, range).last
            let price = now?.day == point.day ? now?.price ?? point.price : point.price
            ChartTooltip(date: point.day.noon) {
                TooltipRow(color: .chartLine, title: "Price") { Text(Format.price(price, currency)) }
                ForEach(trades.prefix(3)) { trade in
                    TooltipRow(color: nil, title: trade.isBuy ? "Bought at" : "Sold at") { Text(Format.price(trade.price, currency)) }
                }
            }
        }
    }

    private struct TradeKey: View {
        var isBuy: Bool

        var body: some View {
            Label { Text(isBuy ? "Bought" : "Sold").foregroundStyle(.secondary) } icon: {
                Image(systemName: isBuy ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
            }
        }
    }

    /// Up for bought, down for sold, with a ring so that it stays readable on the line.
    private struct TradeMark: View {
        var isBuy: Bool

        var body: some View {
            Image(systemName: isBuy ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .font(.system(size: 9))
                .foregroundStyle(Color.primary)
                .padding(2)
                .background(Color(nsColor: .controlBackgroundColor), in: .circle)
        }
    }
}
