import Charts
import FolioCore
import SwiftUI

/// The price of one investment, with the user's own trades on it.
struct PriceChart: View {
    struct Point: Identifiable {
        var day: Day
        var price: Double
        var id: Day { day }
    }

    struct Trade: Identifiable {
        var id: UUID
        var day: Day
        var price: Double
        var isBuy: Bool
    }

    @Environment(AppState.self) private var state
    var holding: Holding
    var transactions: [Transaction]
    var range: ChartRange
    @State private var hovered: Point?

    var body: some View {
        let points = state.workspace.pricePoints(holding.instrument, range).map { Point(day: $0.day, price: $0.price) }
        if points.count > 1 {
            let trades = trades(points)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    LineKey(color: .chartLine, title: "Price")
                    if averagePrice != nil { LineKey(color: .secondary, title: "Your average price", isDashed: true) }
                    if trades.contains(where: \.isBuy) { Label("Bought", systemImage: "arrowtriangle.up.fill").foregroundStyle(.secondary) }
                    if trades.contains(where: { !$0.isBuy }) { Label("Sold", systemImage: "arrowtriangle.down.fill").foregroundStyle(.secondary) }
                }
                .font(.callout).imageScale(.small)
                chart(points, trades)
            }
        } else {
            ContentUnavailableView(
                "No price history", systemImage: "chart.line.uptrend.xyaxis",
                description: Text(
                    holding.priceSource == .manual ? "Prices you enter by hand add up to a chart." : "It appears once the price service has answered."))
        }
    }

    /// The average is in the instrument's currency and on today's scale, so it only fits a chart in the same one.
    private var averagePrice: Double? {
        holding.priceCurrency == holding.instrument.currency && holding.position.quantity > 0 ? holding.position.averagePrice : nil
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

    private func chart(_ points: [Point], _ trades: [Trade]) -> some View {
        let scale = ChartScale.range(points.map(\.price) + trades.map(\.price) + [averagePrice].compactMap { $0 })
        return Chart {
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
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text(Format.price(averagePrice, holding.priceCurrency)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
            }
            ForEach(trades) { trade in
                PointMark(x: .value("Day", trade.day.noon), y: .value("Price", trade.price))
                    .symbol { TradeMark(isBuy: trade.isBuy) }
            }
            if let hovered { crosshair(hovered, trades) }
        }
        .chartYScale(domain: scale)
        .chartYAxis { ChartScale.amountAxis(isHidden: false, span: scale.upperBound - scale.lowerBound) }
        .chartXAxis { ChartScale.dateAxis(range, days: points.first!.day.distance(to: points.last!.day)) }
        .chartOverlay { proxy in
            HoverReader(proxy: proxy) { day in
                hovered = day.flatMap { day in points.min { abs($0.day.distance(to: day)) < abs($1.day.distance(to: day)) } }
            }
        }
        .accessibilityLabel("Price of \(holding.instrument.name) over time")
    }

    @ChartContentBuilder
    private func crosshair(_ point: Point, _ trades: [Trade]) -> some ChartContent {
        RuleMark(x: .value("Day", point.day.noon))
            .foregroundStyle(.secondary.opacity(0.6))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                ChartTooltip(date: point.day.noon) {
                    TooltipRow(color: .chartLine, title: "Price") { Text(Format.price(point.price, holding.priceCurrency)) }
                    ForEach(trades.filter { $0.day == point.day }.prefix(3)) { trade in
                        TooltipRow(color: nil, title: trade.isBuy ? "Bought at" : "Sold at") { Text(Format.price(trade.price, holding.priceCurrency)) }
                    }
                }
            }
        PointMark(x: .value("Day", point.day.noon), y: .value("Price", point.price)).symbolSize(64).foregroundStyle(Color.chartLine)
    }

    /// Up for bought, down for sold, with a ring so that it stays readable on the line.
    private struct TradeMark: View {
        var isBuy: Bool

        var body: some View {
            Image(systemName: isBuy ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .font(.system(size: 9))
                .foregroundStyle(.primary)
                .padding(3)
                .background(Color(nsColor: .controlBackgroundColor), in: .circle)
        }
    }
}
