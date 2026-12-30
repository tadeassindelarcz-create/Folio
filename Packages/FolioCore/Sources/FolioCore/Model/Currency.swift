import Foundation

/// Helpers for the currency codes that appear in statements and price feeds.
///
/// A "currency" here is any code an amount can be stated in. That is usually ISO fiat, but
/// exchanges also quote trades in stablecoins and in other coins, so those are allowed too.
public enum Currency {
    /// Folds pence, cents and agorot quotes into their main currency.
    /// `scale` is what an amount in the original code must be multiplied by.
    public static func normalize(_ raw: String) -> (code: String, scale: Decimal) {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch code {
        case "GBp", "GBX", "GBx", "gbx": return ("GBP", hundredth)
        case "ZAc", "ZAX", "ZAC": return ("ZAR", hundredth)
        case "ILA", "ILa": return ("ILS", hundredth)
        default: return (code.uppercased(), 1)
        }
    }

    private static let hundredth = Decimal(sign: .plus, exponent: -2, significand: 1)

    /// Symbols are matched in this order, so longer ones win over the bare dollar sign.
    static let symbols: [(symbol: String, code: String)] = [
        ("US$", "USD"), ("CA$", "CAD"), ("AU$", "AUD"), ("HK$", "HKD"), ("NZ$", "NZD"),
        ("A$", "AUD"), ("C$", "CAD"), ("S$", "SGD"), ("R$", "BRL"),
        ("€", "EUR"), ("£", "GBP"), ("¥", "JPY"), ("₹", "INR"), ("₩", "KRW"), ("₺", "TRY"),
        ("₴", "UAH"), ("₪", "ILS"), ("฿", "THB"), ("₿", "BTC"),
        ("Kč", "CZK"), ("zł", "PLN"), ("Ft", "HUF"), ("lei", "RON"), ("лв", "BGN"),
        ("$", "USD"),
    ]

    static func code(forSymbol text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let match = symbols.first(where: { $0.symbol == trimmed }) { return match.code }
        if isFiat(trimmed) || ["GBp", "GBx", "ZAc", "ILa"].contains(trimmed) { return trimmed }
        // Lowercase words are text, not codes.
        let isCode = (2...10).contains(trimmed.count)
            && trimmed.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
        return isCode ? trimmed : nil
    }

    public static let fiat: Set<String> = [
        "AED", "ARS", "AUD", "BGN", "BRL", "CAD", "CHF", "CLP", "CNY", "COP", "CZK", "DKK", "EGP",
        "EUR", "GBP", "GEL", "HKD", "HRK", "HUF", "IDR", "ILS", "INR", "ISK", "JPY", "KES", "KRW",
        "KZT", "MAD", "MXN", "MYR", "NGN", "NOK", "NZD", "PEN", "PHP", "PKR", "PLN", "QAR", "RON",
        "RSD", "RUB", "SAR", "SEK", "SGD", "THB", "TRY", "TWD", "UAH", "USD", "VND", "ZAR",
    ]

    public static func isFiat(_ code: String) -> Bool { fiat.contains(code.uppercased()) }

    /// Coins that track a fiat currency one to one. They are valued at the currency they track.
    public static let stablecoins: [String: String] = [
        "USDT": "USD", "USDC": "USD", "BUSD": "USD", "FDUSD": "USD", "TUSD": "USD", "DAI": "USD",
        "USDP": "USD", "PYUSD": "USD", "USDE": "USD", "USDD": "USD", "RLUSD": "USD", "GUSD": "USD",
        "USDS": "USD", "USD1": "USD", "USDG": "USD",
        "EURC": "EUR", "EURT": "EUR", "EURI": "EUR", "EURCV": "EUR", "GBPT": "GBP",
    ]

    /// True for anything that behaves like money in an account: fiat and stablecoins.
    public static func isCashLike(_ code: String) -> Bool {
        isFiat(code) || stablecoins[code.uppercased()] != nil
    }

    /// The choices offered for the main currency, most used first.
    public static let common: [String] = [
        "EUR", "USD", "GBP", "CHF", "CZK", "PLN", "SEK", "NOK", "DKK", "HUF", "RON", "CAD", "AUD", "JPY",
    ]
}
