import FolioCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        List(selection: $state.place) {
            Section {
                Label("Overview", systemImage: "chart.line.uptrend.xyaxis").tag(Place.overview)
                Label("Holdings", systemImage: "square.stack.3d.up").tag(Place.holdings)
                Label("Activity", systemImage: "list.bullet").tag(Place.activity)
            }
            Section("Accounts") {
                ForEach(state.workspace.portfolio.accounts) { summary in
                    AccountRow(summary: summary, currency: state.workspace.portfolio.baseCurrency)
                        .tag(Place.account(summary.id))
                        .contextMenu {
                            Button("Edit Account…") { state.sheet = .account(summary.account) }
                            Button("Delete Account…", role: .destructive) { state.askToDelete(summary.account) }
                        }
                }
                if state.workspace.portfolio.accounts.isEmpty {
                    Text("None yet").foregroundStyle(.secondary).selectionDisabled()
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { PriceStatus() }
        .navigationTitle("Folio")
    }
}

private struct AccountRow: View {
    var summary: AccountSummary
    var currency: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(summary.account.name).lineLimit(1)
                MoneyText(summary.knownTotal, currency).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: summary.account.kind.symbol)
        }
        .padding(.vertical, 2)
    }
}

/// Says how fresh the prices are.
private struct PriceStatus: View {
    @Environment(AppState.self) private var state

    private var status: (text: String, symbol: String, isFresh: Bool) {
        let workspace = state.workspace
        if workspace.isSample { return ("Simulated prices", "sparkles", true) }
        let updated = workspace.lastUpdate.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" }
        switch workspace.status {
        case .live: return ("Live prices", "dot.radiowaves.left.and.right", true)
        case .polling: return (updated ?? "Prices every few minutes", "clock", true)
        case .connecting: return ("Connecting…", "clock", false)
        case .offline: return ("Offline. Showing the last known prices", "wifi.slash", false)
        case .busy(let until):
            return ("Price service is busy. Next try at \(until.formatted(date: .omitted, time: .shortened))", "clock", false)
        case .idle: return ("No prices needed yet", "clock", false)
        }
    }

    var body: some View {
        let status = status
        Label {
            Text(status.text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: status.symbol).foregroundStyle(status.isFresh ? Color.gain : .secondary)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .help("Crypto and US shares update live. Many European exchanges are about 15 minutes behind, and funds get one price a day.")
    }
}
