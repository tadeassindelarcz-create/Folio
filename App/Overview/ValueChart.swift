import Charts
import FolioCore
import SwiftUI

/// Net worth or investments over time.
struct ValueChart: View {
    enum Measure: String, CaseIterable, Identifiable {
        case netWorth, investments

        var id: String { rawValue }
        var title: String { self == .netWorth ? "Net worth" : "Investments" }
    }

    var points: [HistoryPoint]
    var measure: Measure
    var range: ChartRange
    var currency: String

    @State private var hovered: HistoryPoint?
    @Environment(\.hidesAmounts) private var hidesAmounts

    var body: some View {
        if points.count > 1 {
            VStack(alignment: .leading, spacing: 10) {
                if measure == .investments { legend }
                chart
            }
        } else {
            ContentUnavailableView(
                "Not enough days yet", systemImage: "chart.line.uptrend.xyaxis",
                description: Text("The chart starts on the day after your first transaction or balance."))
        }
    }

    private func value(_ point: HistoryPoint) -> Double { measure == .netWorth ? point.netWorth : point.investments }

    private var scale: ClosedRange<Double> {
        ChartScale.range(points.map(value) + (measure == .investments ? points.map(\.invested) : []))
    }

    private var legend: some View {
        HStack(spacing: 16) {
            LineKey(color: .chartLine, title: "Value")
            LineKey(color: .chartMuted, title: "Paid for it")
        }
        .font(.callout)
    }

    private var chart: some View {
        let scale = scale
        return Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Day", point.day.noon), yStart: .value("Bottom", scale.lowerBound), yEnd: .value(measure.title, value(point)))
            }
            .foregroundStyle(ChartScale.wash)
            if measure == .investments {
                ForEach(points) { point in
                    LineMark(
                        x: .value("Day", point.day.noon), y: .value("Paid for it", point.invested), series: .value("Line", "Paid for it"))
                }
                .foregroundStyle(Color.chartMuted)
                .lineStyle(ChartScale.line)
            }
            ForEach(points) { point in
                LineMark(x: .value("Day", point.day.noon), y: .value(measure.title, value(point)), series: .value("Line", measure.title))
            }
            .foregroundStyle(Color.chartLine)
            .lineStyle(ChartScale.line)
            if let hovered { crosshair(hovered) }
        }
        .chartYScale(domain: scale)
        .chartYAxis { ChartScale.amountAxis(isHidden: hidesAmounts, span: scale.upperBound - scale.lowerBound) }
        .chartXAxis { ChartScale.dateAxis(range, days: points.first!.day.distance(to: points.last!.day)) }
        .chartOverlay { proxy in
            HoverReader(proxy: proxy) { day in hovered = day.flatMap(nearest) }
        }
        .accessibilityLabel("\(measure.title) over time")
    }

    @ChartContentBuilder
    private func crosshair(_ point: HistoryPoint) -> some ChartContent {
        RuleMark(x: .value("Day", point.day.noon))
            .foregroundStyle(.secondary.opacity(0.6))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                ChartTooltip(date: point.day.noon) {
                    TooltipRow(color: .chartLine, title: measure.title) { MoneyText(value(point), currency) }
                    if measure == .investments {
                        TooltipRow(color: .chartMuted, title: "Paid for it") { MoneyText(point.invested, currency) }
                        TooltipRow(color: nil, title: "Gain so far") { MoneyText(point.gain, currency, signed: true) }
                    }
                }
            }
        PointMark(x: .value("Day", point.day.noon), y: .value(measure.title, value(point)))
            .symbolSize(130).foregroundStyle(Color(nsColor: .controlBackgroundColor))
        PointMark(x: .value("Day", point.day.noon), y: .value(measure.title, value(point)))
            .symbolSize(64).foregroundStyle(Color.chartLine)
    }

    private func nearest(_ day: Day) -> HistoryPoint? {
        points.min { abs($0.day.distance(to: day)) < abs($1.day.distance(to: day)) }
    }
}

/// The same numbers as the chart, newest first.
struct HistoryTable: View {
    var points: [HistoryPoint]
    var currency: String

    var body: some View {
        Table(points.reversed()) {
            TableColumn("Day") { Text(Format.day($0.day.noon)) }
            TableColumn("Net worth") { MoneyText($0.netWorth, currency).monospacedDigit() }
            TableColumn("Investments") { MoneyText($0.investments, currency).monospacedDigit() }
            TableColumn("Paid for them") { MoneyText($0.invested, currency).monospacedDigit() }
            TableColumn("Cash") { MoneyText($0.cash, currency).monospacedDigit() }
        }
    }
}
