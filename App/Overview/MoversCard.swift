import FolioCore
import SwiftUI

/// The holdings that moved most since the last close.
struct MoversCard: View {
    @Environment(AppState.self) private var state
    var portfolio: Portfolio

    private var movers: [Holding] {
        portfolio.holdings.filter { $0.dayChangeRatio != nil }
            .sorted { abs($0.dayChangeRatio ?? 0) > abs($1.dayChangeRatio ?? 0) }.prefix(6).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Biggest moves today").font(.headline)
            if movers.isEmpty {
                Text("Moves show up here once prices arrive.").foregroundStyle(.secondary)
            }
            ForEach(movers) { holding in
                Button { state.show(holding.id) } label: { MoverRow(holding: holding, currency: portfolio.baseCurrency) }
                    .buttonStyle(.plain)
            }
        }
        .card(fillsHeight: true)
    }

    private struct MoverRow: View {
        var holding: Holding
        var currency: String
        @State private var isHovered = false

        var body: some View {
            HStack(spacing: 10) {
                AssetBadge(assetClass: holding.instrument.assetClass)
                VStack(alignment: .leading, spacing: 1) {
                    Text(holding.instrument.name).lineLimit(1)
                    if let price = holding.price {
                        Text(Format.price(price, holding.priceCurrency)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    ChangeText(ratio: holding.dayChangeRatio, currency: currency).monospacedDigit()
                    MoneyText(holding.dayChange, currency, signed: true).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3).padding(.horizontal, 6)
            .background(.primary.opacity(isHovered ? 0.05 : 0), in: .rect(cornerRadius: 8))
            .padding(.horizontal, -6)
            .contentShape(.rect)
            .onHover { isHovered = $0 }
            .accessibilityElement(children: .combine)
        }
    }
}
