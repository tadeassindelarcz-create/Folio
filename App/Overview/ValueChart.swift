import Charts
import FolioCore
import SwiftUI

/// Net worth or investments over time.
struct ValueChart: View, Equatable {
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
    @Environment(AppState.self) private var state

    /// Prices move all the time. The chart is only drawn again when that can be seen.
    nonisolated static func == (old: ValueChart, new: ValueChart) -> Bool {
        guard old.measure == new.measure, old.range == new.range, old.currency == new.currency, old.points.count == new.points.count,
            old.points.dropLast() == new.points.dropLast(), let before = old.points.last, let after = new.points.last
        else { return false }
        return before.day == after.day && before.invested == after.invested
            && ChartScale.looksTheSame(old.value(before), new.value(after), after: old.points.dropLast().map(old.value))
    }

    var body: some View {
        if !ChartSupport.isAvailable {
            ChartSupport.notice
        } else if points.count > 1 {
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

    private nonisolated func value(_ point: HistoryPoint) -> Double { measure == .netWorth ? point.netWorth : point.investments }

    private var scale: ClosedRange<Double> {
        ChartScale.range(points.map(value) + (measure == .investments ? points.map(\.invested) : []))
    }

    private var legend: some View {
        HStack(spacing: 16) {
            LineKey(color: .chartLine, title: "Value")
            LineKey(color: .chartMuted, title: "Invested")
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
                        x: .value("Day", point.day.noon), y: .value("Invested", point.invested), series: .value("Line", "Invested"))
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
            .foregroundStyle(Color.secondary.opacity(0.6))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                Tooltip(workspace: state.workspace, point: point, measure: measure, currency: currency)
            }
        PointMark(x: .value("Day", point.day.noon), y: .value(measure.title, value(point)))
            .symbolSize(130).foregroundStyle(Color(nsColor: .controlBackgroundColor))
        PointMark(x: .value("Day", point.day.noon), y: .value(measure.title, value(point)))
            .symbolSize(64).foregroundStyle(Color.chartLine)
    }

    private func nearest(_ day: Day) -> HistoryPoint? {
        points.min { abs($0.day.distance(to: day)) < abs($1.day.distance(to: day)) }
    }

    /// Today's numbers go on while the chart stands still, so they are looked up here.
    private struct Tooltip: View {
        var workspace: Workspace
        var point: HistoryPoint
        var measure: Measure
        var currency: String

        var body: some View {
            let today = workspace.today
            let point = today?.day == point.day ? today ?? point : point
            ChartTooltip(date: point.day.noon) {
                TooltipRow(color: .chartLine, title: measure.title) {
                    MoneyText(measure == .netWorth ? point.netWorth : point.investments, currency)
                }
                if measure == .investments {
                    TooltipRow(color: .chartMuted, title: "Invested") { MoneyText(point.invested, currency) }
                    TooltipRow(color: nil, title: "Total gain") { MoneyText(point.gain, currency, signed: true) }
                }
            }
        }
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
            TableColumn("Invested") { MoneyText($0.invested, currency).monospacedDigit() }
            TableColumn("Cash") { MoneyText($0.cash, currency).monospacedDigit() }
        }
    }
}
