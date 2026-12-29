import FolioCore
import SwiftUI

extension View {
    /// The rounded surface that groups things on a page. Cards in one row can share the height of the tallest.
    func card(padding: CGFloat = 16, fillsHeight: Bool = false) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)) }
    }
}

/// A scrolling page with even margins that does not grow too wide to read.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(20)
                .frame(maxWidth: 1240, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }
}

/// A single figure with its name.
struct StatTile<Detail: View>: View {
    var title: String
    var help: String?
    var value: Double?
    var currency: String
    var signed = false
    @ViewBuilder var detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            MoneyText(value, currency, signed: signed).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            detail.font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .card(padding: 14)
        .accessibilityElement(children: .combine)
        .help(help ?? "")
    }
}

/// A line across the top of a page that explains something and offers what to do about it.
struct Banner<Actions: View>: View {
    var symbol: String
    var title: String
    var message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HStack { actions }.layoutPriority(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.tint.opacity(0.09), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .contain)
    }
}

/// A text field for a number, which accepts both "1.5" and "1,5".
struct NumberField: View {
    var title: String
    @Binding var value: Decimal?
    var prompt = ""
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var isWrong: Bool { !text.isEmpty && TypedNumber.parse(text) == nil }

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt))
            .monospacedDigit()
            .focused($isFocused)
            .foregroundStyle(isWrong ? Color.loss : .primary)
            .help(isWrong ? "This is not a number." : "")
            .onAppear { show(value) }
            .onChange(of: text) { value = TypedNumber.parse(text) }
            .onChange(of: value) { if value != TypedNumber.parse(text) { show(value) } }
            .accessibilityHint(isWrong ? "Not a number" : "")
    }

    private func show(_ number: Decimal?) {
        text = number.map { TypedNumber.text($0) } ?? ""
    }
}

/// The usual currencies first, then any other one that is already in use.
struct CurrencyPicker: View {
    var title: String
    @Binding var code: String
    var others: Set<String> = []

    private var codes: [String] {
        let extra = others.union([code]).subtracting(Currency.common).filter { !$0.isEmpty }
        return Currency.common + extra.sorted()
    }

    var body: some View {
        Picker(title, selection: $code) {
            ForEach(codes, id: \.self) { code in
                Text(Locale.current.localizedString(forCurrencyCode: code).map { "\(code) – \($0)" } ?? code).tag(code)
            }
        }
    }
}

/// Turns the day picked in a calendar into the moment that stands for it.
enum PickedDate {
    /// Statements and prices count days in UTC, so a date without a time is stored as midday there.
    static func moment(for picked: Date, now: Date = Date()) -> Date {
        let calendar = Calendar.current
        if calendar.isDate(picked, inSameDayAs: now) { return now }
        let parts = calendar.dateComponents([.year, .month, .day], from: picked)
        return Day(year: parts.year ?? 2000, month: parts.month ?? 1, day: parts.day ?? 1).noon
    }
}

extension AssetClass {
    var symbol: String {
        switch self {
        case .stock: "building.2"
        case .etf: "square.stack.3d.up"
        case .fund: "briefcase"
        case .crypto: "bitcoinsign"
        }
    }
}

extension Account.Kind {
    var symbol: String {
        switch self {
        case .brokerage: "chart.xyaxis.line"
        case .crypto: "bitcoinsign.circle"
        case .bank: "building.columns"
        case .savings: "banknote"
        }
    }
}

/// A small tile that shows what kind of investment something is.
struct AssetBadge: View {
    var assetClass: AssetClass

    var body: some View {
        Image(systemName: assetClass.symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 7))
            .accessibilityLabel(assetClass.title)
    }
}
