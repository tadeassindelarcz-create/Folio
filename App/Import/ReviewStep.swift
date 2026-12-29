import FolioCore
import SwiftUI

/// Shows what an import would add, before it does.
struct ReviewStep: View {
    @Environment(AppState.self) private var state
    @Bindable var session: ImportSession
    var plan: ImportPlan
    @State private var showsSkipped = false

    /// The plan's own account stands for a new one. A picker needs a value for that too.
    private enum Target: Hashable {
        case new
        case existing(UUID)
    }

    var body: some View {
        let instruments = Dictionary(plan.instruments.map { ($0.id, $0) }) { first, _ in first }
        VStack(alignment: .leading, spacing: 12) {
            summary
            destination
            if !plan.gaps.isEmpty { gaps(instruments) }
            if plan.rows.isEmpty {
                Spacer()
            } else {
                rows(instruments)
            }
            if !plan.skipped.isEmpty { skipped }
        }
        .padding(16)
    }

    // MARK: Parts

    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(headline).font(.title3.weight(.semibold)).accessibilityIdentifier("import-summary")
            if let detail { Text(detail).foregroundStyle(.secondary) }
        }
    }

    private var headline: String {
        var parts: [String] = []
        if plan.newTransactionCount > 0 { parts.append(Format.count(plan.newTransactionCount, "new transaction", "new transactions")) }
        if !plan.balances.isEmpty { parts.append(Format.count(plan.balances.count, "new balance", "new balances")) }
        return parts.isEmpty ? "Everything in this file is already in Folio" : parts.joined(separator: " and ")
    }

    private var detail: String? {
        guard plan.duplicateCount > 0 || plan.knownBalances > 0, plan.hasChanges else { return nil }
        var parts: [String] = []
        if plan.duplicateCount > 0 { parts.append(Format.count(plan.duplicateCount, "transaction", "transactions")) }
        if plan.knownBalances > 0 { parts.append(Format.count(plan.knownBalances, "balance", "balances")) }
        return "\(parts.joined(separator: " and ")) from this file \(plan.duplicateCount + plan.knownBalances == 1 ? "is" : "are") already in Folio and left out."
    }

    private var destination: some View {
        HStack(spacing: 14) {
            Picker("Put into", selection: target) {
                ForEach(state.workspace.library.accounts) { Text($0.name).tag(Target.existing($0.id)) }
                Divider()
                Text("New account").tag(Target.new)
            }
            .fixedSize()
            if plan.isNewAccount {
                TextField("Account name", text: $session.newAccountName, prompt: Text("Account name"))
                    .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 220)
            }
            if session.statement?.needsCurrency == true {
                CurrencyPicker(title: "Amounts are in", code: $session.currency).fixedSize()
            }
            Spacer(minLength: 0)
        }
    }

    private var target: Binding<Target> {
        Binding(
            get: { session.accountID.map(Target.existing) ?? .new },
            set: { if case .existing(let id) = $0 { session.accountID = id } else { session.accountID = nil } })
    }

    private func gaps(_ instruments: [UUID: Instrument]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("The statement lists more than its transactions add up to", systemImage: "clock.arrow.circlepath").fontWeight(.semibold)
            Text("You probably bought these before the statement begins. Folio can add them as held from the start, or you can import earlier statements later.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(plan.gaps.prefix(6)) { gap in
                Toggle(isOn: includesGap(gap.id)) {
                    let name = instruments[gap.instrumentID]?.name ?? ""
                    Text(
                        gap.missing > 0
                            ? "Add \(Format.quantity(gap.missing)) × \(name)"
                            : "\(name): the statement lists \(Format.quantity(gap.listed)), the transactions \(Format.quantity(gap.calculated))")
                }
                .disabled(gap.missing <= 0)
            }
            if plan.gaps.count > 6 { Text("and \(plan.gaps.count - 6) more").foregroundStyle(.secondary) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.tint.opacity(0.08), in: .rect(cornerRadius: 10))
    }

    private func rows(_ instruments: [UUID: Instrument]) -> some View {
        Table(plan.rows) {
            TableColumn("") { row in
                Toggle("Import this row", isOn: includesRow(row.id)).labelsHidden()
            }
            .width(24)
            TableColumn("Date") { row in Text(Format.day(row.transaction.date)).monospacedDigit().foregroundStyle(ink(row)) }
                .width(min: 80, ideal: 95, max: 120)
            TableColumn("Type") { row in Text(row.transaction.kind.title).foregroundStyle(ink(row)) }
                .width(min: 70, ideal: 85, max: 110)
            TableColumn("Investment") { row in
                Text(row.transaction.instrumentID.flatMap { instruments[$0]?.name } ?? row.transaction.note).lineLimit(1).foregroundStyle(ink(row))
            }
            .width(min: 140, ideal: 230)
            TableColumn("Quantity") { row in
                Text(row.transaction.quantity == 0 ? "–" : Format.quantity(row.transaction.quantity)).monospacedDigit().foregroundStyle(ink(row))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 90)
            TableColumn("Total") { row in
                Text(row.transaction.grossAmount.map { Format.money($0, row.transaction.currency) } ?? "–").monospacedDigit().foregroundStyle(ink(row))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 90, ideal: 110)
            TableColumn("") { row in
                Text(row.isDuplicate ? "Already in Folio" : "").foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 110, max: 130)
        }
    }

    private func ink(_ row: ImportPlan.Row) -> Color { row.isIncluded ? .primary : .secondary }

    private var skipped: some View {
        DisclosureGroup(isExpanded: $showsSkipped) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(plan.skipped, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Row \(item.row)").foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                            Text(item.reason).frame(width: 260, alignment: .leading)
                            Text(item.text).foregroundStyle(.secondary).lineLimit(1).help(item.text)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 110)
        } label: {
            Text("\(Format.count(plan.skipped.count, "row was", "rows were")) left out")
        }
    }

    // MARK: Bindings

    private func includesRow(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { session.plan?.rows.first { $0.id == id }?.isIncluded ?? false },
            set: { isOn in
                if let index = session.plan?.rows.firstIndex(where: { $0.id == id }) { session.plan?.rows[index].isIncluded = isOn }
            })
    }

    private func includesGap(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { session.plan?.gaps.first { $0.id == id }?.isIncluded ?? false },
            set: { isOn in
                if let index = session.plan?.gaps.firstIndex(where: { $0.id == id }) { session.plan?.gaps[index].isIncluded = isOn }
            })
    }
}
