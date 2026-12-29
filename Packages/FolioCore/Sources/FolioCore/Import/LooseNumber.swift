import Foundation

public enum DecimalMark: String, Codable, Sendable { case point, comma }

/// Reads amounts the way people and brokers write them:
/// `$1,234.56`, `1.234,56 €`, `(0.01)`, `-€30.93`, `89,162.28 SEK`, `0.01BTC`, `1.2E-5`.
public enum LooseNumber {
    public struct Money: Equatable, Sendable {
        public var value: Decimal
        /// The code or symbol next to the number, folded to a main currency.
        public var currency: String?
    }

    public static func parse(_ text: String, mark: DecimalMark? = nil) -> Decimal? {
        parseMoney(text, mark: mark)?.value
    }

    /// Returns nil for anything that is not a single amount, so dates and sentences are rejected.
    public static func parseMoney(_ text: String, mark: DecimalMark? = nil) -> Money? {
        // Scientific notation, as Excel and some exchanges write very small numbers.
        if let exponentValue = scientific(text) { return Money(value: exponentValue, currency: nil) }

        var before = ""
        var digits = ""
        var after = ""
        var negative = false
        var trailingMinus = false

        for scalar in text.unicodeScalars {
            switch scalar {
            case "0"..."9":
                guard !trailingMinus else { return nil }  // 2024-01-02 is a date
                if after.isEmpty { digits.unicodeScalars.append(scalar) } else { after.unicodeScalars.append(scalar) }
            case ".", ",":
                if after.isEmpty { digits.unicodeScalars.append(scalar) }
            case "-", "\u{2212}", "\u{2013}":
                negative = true
                if digits.contains(where: \.isNumber) { trailingMinus = true }
            case "(":
                negative = true
            case ")", "+", " ", "\u{A0}", "\u{202F}", "\u{2009}", "'", "\u{2019}", "\t":
                continue
            default:
                if digits.contains(where: \.isNumber) { after.unicodeScalars.append(scalar) }
                else { before.unicodeScalars.append(scalar) }
            }
        }
        guard digits.contains(where: \.isNumber) else { return nil }

        guard let plain = plainDigits(digits, mark: mark), var value = Decimal(string: plain, locale: .posix)
        else { return nil }
        if negative { value.negate() }

        let units = [before, after].filter { !$0.isEmpty && $0 != "%" }
        guard let unit = units.first else { return Money(value: value, currency: nil) }
        guard units.count == 1, let code = Currency.code(forSymbol: unit) else { return nil }
        let normalized = Currency.normalize(code)
        return Money(value: value * normalized.scale, currency: normalized.code)
    }

    private static func scientific(_ text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let split = trimmed.firstIndex(where: { $0 == "e" || $0 == "E" }) else { return nil }
        let mantissa = trimmed[..<split]
        let exponent = trimmed[trimmed.index(after: split)...]
        guard !mantissa.isEmpty, Int(exponent) != nil,
            mantissa.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-" || $0 == "+") })
        else { return nil }
        return Decimal(string: trimmed, locale: .posix)
    }

    /// Removes grouping and turns the decimal mark into a point.
    private static func plainDigits(_ raw: String, mark: DecimalMark?) -> String? {
        var text = raw
        while let last = text.last, last == "." || last == "," { text.removeLast() }
        guard !text.isEmpty else { return nil }

        let points = text.filter { $0 == "." }.count
        let commas = text.filter { $0 == "," }.count
        let decimal: Character?

        if points > 0 && commas > 0 {
            // Whichever comes last is the decimal mark: 1,234.56 and 1.234,56.
            decimal = text.last { $0 == "." || $0 == "," }
        } else if points + commas == 0 {
            decimal = nil
        } else {
            let separator: Character = points > 0 ? "." : ","
            let count = points + commas
            let parts = text.split(separator: separator, omittingEmptySubsequences: false)
            let looksGrouped = count > 1
                || (parts[1].count == 3 && (1...3).contains(parts[0].count) && parts[0] != "0")
            if count > 1 {
                decimal = nil
            } else if !looksGrouped {
                decimal = separator
            } else if let mark {
                decimal = (mark == .point) == (separator == ".") ? separator : nil
            } else {
                // "1.234" is far more often a price than one thousand; "1,234" is the reverse.
                decimal = separator == "." ? separator : nil
            }
        }

        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            if character == decimal { result.append(".") }
            else if character != "." && character != "," { result.append(character) }
        }
        return result.hasPrefix(".") ? "0" + result : result
    }

    /// Works out which decimal mark a file uses from the cells that leave no doubt.
    /// Returns nil when there is no evidence, or evidence for both.
    public static func detectMark(in samples: some Sequence<String>) -> DecimalMark? {
        var point = 0
        var comma = 0
        for sample in samples {
            let kept = sample.filter { $0 == "." || $0 == "," || ($0.isASCII && $0.isNumber) }
            guard kept.contains(where: \.isNumber) else { continue }
            let points = kept.filter { $0 == "." }.count
            let commas = kept.filter { $0 == "," }.count
            if points > 0 && commas > 0 {
                if kept.last(where: { $0 == "." || $0 == "," }) == "." { point += 1 } else { comma += 1 }
            } else if points + commas == 1 {
                let parts = kept.split(separator: points == 1 ? "." : ",", omittingEmptySubsequences: false)
                let ambiguous = parts[1].count == 3 && (1...3).contains(parts[0].count) && parts[0] != "0"
                if !ambiguous { if points == 1 { point += 1 } else { comma += 1 } }
            }
        }
        if point > 0 && comma == 0 { return .point }
        if comma > 0 && point == 0 { return .comma }
        return nil
    }
}
