import Foundation

/// Reads numbers that people type.
///
/// A statement has many numbers that show which decimal mark it uses. A text field has one, so the Mac's
/// region decides where the text alone does not: "1.234" is a thousand and some in Germany and one and a bit in Czechia,
/// where nobody groups with a point.
public enum TypedNumber {
    public static func parse(_ text: String, locale: Locale = .current) -> Decimal? {
        let ignored: Set<Character> = [" ", "\u{A0}", "\u{202F}", "\u{2009}", "'", "’"]
        var digits = text.filter { !ignored.contains($0) }.replacingOccurrences(of: "−", with: "-")
        let isNegative = digits.hasPrefix("-")
        if isNegative { digits.removeFirst() }
        guard digits.contains(where: \.isNumber), digits.allSatisfy({ ("0"..."9").contains($0) || $0 == "." || $0 == "," }) else { return nil }

        let points = digits.count { $0 == "." }
        let commas = digits.count { $0 == "," }
        var decimalMark: Character?
        if points > 0, commas > 0 {
            // The one that comes last separates the decimals, and it can only be there once.
            decimalMark = digits.lastIndex(of: ".")! > digits.lastIndex(of: ",")! ? "." : ","
            guard digits.count(where: { $0 == decimalMark }) == 1 else { return nil }
        } else if points + commas == 1 {
            let mark: Character = points == 1 ? "." : ","
            let parts = digits.split(separator: mark, omittingEmptySubsequences: false)
            let looksGrouped = parts[1].count == 3 && (1...3).contains(parts[0].count) && parts[0] != "0"
            decimalMark = looksGrouped && String(mark) == locale.groupingSeparator ? nil : mark
        }

        let whole = digits.split(separator: decimalMark ?? "\0", omittingEmptySubsequences: false)
        let head = whole[0]
        // Groups have three digits. Anything else is a typing mistake.
        let groups = head.split(whereSeparator: { $0 == "." || $0 == "," })
        guard groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        let plain = groups.joined() + (whole.count > 1 ? "." + whole[1] : "")
        guard let value = Decimal(string: "0" + plain, locale: .posix) else { return nil }
        return isNegative ? -value : value
    }

    /// How a number goes back into a text field: ungrouped, with the region's decimal mark.
    public static func text(_ value: Decimal, locale: Locale = .current) -> String {
        value.plainText.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }
}
