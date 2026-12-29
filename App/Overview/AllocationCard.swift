import FolioCore
import SwiftUI

/// How the net worth is spread out, as ranked bars.
struct AllocationCard: View {
    enum Grouping: String, CaseIterable, Identifiable {
        case kind, holding, currency, account

        var id: String { rawValue }
        var title: String {
            switch self {
            case .kind: "By type"
            case .holding: "By holding"
            case .currency: "By currency"
            case .account: "By account"
            }
        }
    }

    struct Part: Identifiable {
        var name: String
        var value: Double
        var id: String { name }
    }

    var portfolio: Portfolio
    @AppStorage("allocationGrouping") private var grouping = Grouping.kind

    var body: some View {
        let parts = parts
        let total = parts.reduce(0) { $0 + $1.value }
        let largest = parts.map(\.value).max() ?? 1
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Allocation").font(.headline)
                Spacer()
                Picker("Group", selection: $grouping) {
                    ForEach(Grouping.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
                .help(grouping == .currency ? "The currency that each investment trades in. Coins trade in all of them." : "")
            }
            ForEach(parts) { part in
                PartRow(part: part, share: total > 0 ? part.value / total : 0, length: part.value / largest, currency: portfolio.baseCurrency)
            }
        }
        .card(fillsHeight: true)
    }

    private var parts: [Part] {
        var sums: [String: Double] = [:]
        switch grouping {
        case .kind:
            for holding in portfolio.holdings { sums[holding.instrument.assetClass.pluralTitle, default: 0] += holding.value ?? 0 }
            sums["Cash", default: 0] += portfolio.cash
        case .holding:
            for holding in portfolio.holdings { sums[holding.instrument.name, default: 0] += holding.value ?? 0 }
            sums["Cash", default: 0] += portfolio.cash
        case .currency:
            for holding in portfolio.holdings {
                let kind = holding.instrument.assetClass
                sums[kind == .crypto ? kind.pluralTitle : holding.priceCurrency, default: 0] += holding.value ?? 0
            }
            for line in portfolio.accounts.flatMap(\.cashLines) { sums[line.key.currency, default: 0] += line.value ?? 0 }
        case .account:
            for account in portfolio.accounts { sums[account.account.name, default: 0] += account.total }
        }
        let sorted = sums.filter { $0.value > 0 }.map { Part(name: $0.key, value: $0.value) }.sorted { ($0.value, $1.name) > ($1.value, $0.name) }
        guard sorted.count > 8 else { return sorted }
        let rest = sorted.dropFirst(7)
        return sorted.prefix(7) + [Part(name: "\(rest.count) others", value: rest.reduce(0) { $0 + $1.value })]
    }

    private struct PartRow: View {
        var part: Part
        var share: Double
        var length: Double
        var currency: String

        var body: some View {
            VStack(spacing: 5) {
                HStack {
                    Text(part.name).lineLimit(1)
                    Spacer(minLength: 8)
                    MoneyText(part.value, currency).foregroundStyle(.secondary).monospacedDigit()
                    Text(Format.percent(share, signed: false, digits: 1)).monospacedDigit().frame(width: 56, alignment: .trailing)
                }
                GeometryReader { geometry in
                    UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                        .fill(Color.chartLine)
                        .frame(width: max(2, geometry.size.width * length))
                }
                .frame(height: 6)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
