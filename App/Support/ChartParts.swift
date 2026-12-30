import Charts
import FolioCore
import Metal
import SwiftUI

/// Apple's charts are drawn by the graphics card. In a virtual Intel Mac they bring the whole app down, so there they are left out.
enum ChartSupport {
    static let isAvailable: Bool = {
        #if arch(x86_64)
        guard let card = MTLCreateSystemDefaultDevice() else { return false }
        return card.supportsFamily(.mac2) && !card.name.localizedCaseInsensitiveContains("paravirtual")
        #else
        return true
        #endif
    }()

    static var notice: some View {
        ContentUnavailableView(
            "No chart on this Mac", systemImage: "chart.line.uptrend.xyaxis",
            description: Text("A virtual Intel Mac has no graphics card that can draw it. Everything else works."))
    }
}

/// What the charts in the app have in common.
enum ChartScale {
    static let line = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
    static let wash = LinearGradient(colors: [Color.chartLine.opacity(0.18), Color.chartLine.opacity(0.02)], startPoint: .top, endPoint: .bottom)

    /// Leaves a little air. The axis starts at zero when the values come near it, and zooms in otherwise.
    static func range(_ values: [Double]) -> ClosedRange<Double> {
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let spread = high - low
        let air = max(spread * 0.08, abs(high) * 0.002, 0.000_001)
        let bottom = low >= 0 && low < spread * 0.5 ? 0 : low - air
        return bottom...(high + air)
    }

    /// True when a line through these values looks the same with either number at its end. Most new prices move it by less than a pixel.
    /// The numbers are rounded instead of compared with each other, so that many small steps in one direction are noticed too.
    static func looksTheSame(_ old: Double, _ new: Double, after values: [Double]) -> Bool {
        guard old != new else { return true }
        guard let low = values.min(), let high = values.max(), high > low else { return false }
        let pixel = (high - low) / 300
        return (old / pixel).rounded() == (new / pixel).rounded()
    }

    static func amountAxis(isHidden: Bool, span: Double) -> some AxisContent {
        AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { mark in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.chartGrid)
            AxisValueLabel {
                if !isHidden, let value = mark.as(Double.self) {
                    Text(label(value, span: span)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }

    /// "60K" when the steps are big enough for it, else the whole number.
    private static func label(_ value: Double, span: Double) -> String {
        if span >= 8000 { return value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) }
        let digits = span < 0.05 ? 4 : span < 5 ? 2 : span < 40 ? 1 : 0
        return value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func dateAxis(_ range: ChartRange, days: Int) -> some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 6)) { _ in
            // Inside a chart, plain .secondary would be a pale version of the line's colour.
            AxisValueLabel(format: dateFormat(range, days: days)).foregroundStyle(Color.secondary)
        }
    }

    private static func dateFormat(_ range: ChartRange, days: Int) -> Date.FormatStyle {
        if days <= 8 { return .dateTime.weekday(.abbreviated).day() }
        if days <= 120 { return .dateTime.day().month(.abbreviated) }
        if days <= 370 { return .dateTime.month(.abbreviated) }
        if days <= 800 { return .dateTime.month(.abbreviated).year() }
        return .dateTime.year()
    }
}

/// Turns the pointer's place over a chart into a day.
struct HoverReader: View {
    var proxy: ChartProxy
    var onChange: (Day?) -> Void

    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(.clear).contentShape(.rect)
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard let plot = proxy.plotFrame else { return }
                        let date: Date? = proxy.value(atX: location.x - geometry[plot].origin.x)
                        onChange(date.map { Day($0) })
                    case .ended:
                        onChange(nil)
                    }
                }
        }
    }
}

struct ChartTooltip<Rows: View>: View {
    var date: Date
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())).font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) { rows }
        }
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)) }
    }
}

struct TooltipRow<Value: View>: View {
    var color: Color?
    var title: String
    @ViewBuilder var value: Value

    var body: some View {
        GridRow {
            HStack(spacing: 6) {
                Capsule().fill(color ?? .clear).frame(width: 12, height: 3)
                Text(title).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            value.fontWeight(.semibold).monospacedDigit().lineLimit(1).fixedSize().gridColumnAlignment(.trailing)
        }
        .font(.callout)
    }
}

/// Names a line of a chart.
struct LineKey: View {
    var color: Color
    var title: String
    var isDashed = false

    var body: some View {
        HStack(spacing: 6) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1.5))
                path.addLine(to: CGPoint(x: 18, y: 1.5))
            }
            .stroke(color, style: StrokeStyle(lineWidth: isDashed ? 1.5 : 3, lineCap: isDashed ? .butt : .round, dash: isDashed ? [5, 3] : []))
            .frame(width: 18, height: 3)
            Text(title).foregroundStyle(.secondary)
        }
    }
}

/// A tiny line without axes, for tables.
struct Sparkline: View {
    var values: [Double]

    var body: some View {
        GeometryReader { geometry in
            if values.count > 1, let low = values.min(), let high = values.max() {
                let size = geometry.size
                let spread = max(high - low, .leastNonzeroMagnitude)
                let place = { (index: Int) in
                    CGPoint(
                        x: size.width * CGFloat(index) / CGFloat(values.count - 1),
                        y: 3 + (size.height - 6) * (1 - CGFloat((values[index] - low) / spread)))
                }
                Path { path in
                    path.move(to: place(0))
                    for index in values.indices.dropFirst() { path.addLine(to: place(index)) }
                }
                .stroke(Color.chartMuted, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                Circle().fill(Color.chartLine).frame(width: 5, height: 5).position(place(values.count - 1))
            }
        }
        .accessibilityHidden(true)
    }
}
