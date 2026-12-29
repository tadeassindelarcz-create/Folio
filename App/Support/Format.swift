import FolioCore
import SwiftUI

/// Numbers and dates the way the Mac's region writes them.
enum Format {
    static func money(_ value: Double, _ currency: String, signed: Bool = false) -> String {
        guard Currency.isFiat(currency) else {
            return "\(quantity(Decimal(measured: value))) \(currency)"
        }
        // Without this a tiny loss shows as "-0.00".
        let rounded = (value * 100).rounded() / 100
        let style = FloatingPointFormatStyle<Double>.Currency(code: currency)
        return (rounded == 0 ? 0 : value).formatted(signed ? style.sign(strategy: .always(showZero: false)) : style)
    }

    static func money(_ value: Decimal, _ currency: String) -> String { money(value.doubleValue, currency) }

    /// Prices below one, as many coins have, keep more digits.
    static func price(_ value: Double, _ currency: String) -> String {
        guard Currency.isFiat(currency) else { return "\(quantity(Decimal(measured: value))) \(currency)" }
        let digits = abs(value) >= 1 || value == 0 ? 2...2 : 2...6
        return value.formatted(.currency(code: currency).precision(.fractionLength(digits)))
    }

    static func percent(_ ratio: Double, signed: Bool = true, digits: Int = 2) -> String {
        let style = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(digits))
        return ratio.formatted(signed ? style.sign(strategy: .always(includingZero: false)) : style)
    }

    static func quantity(_ value: Decimal) -> String { value.formatted(.number.precision(.fractionLength(0...8))) }

    static func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }

    static func count(_ number: Int, _ one: String, _ many: String) -> String {
        number == 1 ? "1 \(one)" : "\(number.formatted()) \(many)"
    }

    /// Dots in place of an amount that is hidden.
    static let hidden = "•••••"
}

extension EnvironmentValues {
    /// Set when the user hides amounts, for instance to share the screen.
    @Entry var hidesAmounts = false
}

/// An amount that rolls to its new value and disappears when amounts are hidden.
struct MoneyText: View {
    var value: Double?
    var currency: String
    var signed = false
    @Environment(\.hidesAmounts) private var hidesAmounts

    init(_ value: Double?, _ currency: String, signed: Bool = false) {
        self.value = value
        self.currency = currency
        self.signed = signed
    }

    var body: some View {
        if hidesAmounts {
            Text(Format.hidden).accessibilityLabel("Hidden amount")
        } else if let value {
            Text(Format.money(value, currency, signed: signed))
                .contentTransition(.numericText(value: value))
                .animation(.snappy(duration: 0.3), value: value)
        } else {
            Text("–").foregroundStyle(.secondary).accessibilityLabel("Not known")
        }
    }
}

/// A gain or a loss: an arrow, the amount and the percentage. The colour only repeats what the arrow says.
struct ChangeText: View {
    var amount: Double?
    var ratio: Double?
    var currency: String
    var showsArrow = true

    private var direction: Double { amount ?? ratio ?? 0 }

    var body: some View {
        if amount == nil, ratio == nil {
            Text("–").foregroundStyle(.secondary)
        } else {
            HStack(spacing: 4) {
                if showsArrow, direction != 0 {
                    Image(systemName: direction > 0 ? "arrow.up.right" : "arrow.down.right")
                        .imageScale(.small).fontWeight(.semibold)
                        .accessibilityLabel(direction > 0 ? "Up" : "Down")
                }
                if let amount { MoneyText(amount, currency, signed: true) }
                if let ratio { Text(amount == nil ? Format.percent(ratio) : "(\(Format.percent(ratio)))") }
            }
            .foregroundStyle(ChangeText.color(direction))
        }
    }

    static func color(_ value: Double) -> Color { value > 0 ? .gain : value < 0 ? .loss : .secondary }
}
