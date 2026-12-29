import Foundation

/// The newest price of something, as a feed reported it.
public struct Quote: Codable, Hashable, Sendable {
    public enum Session: String, Codable, Sendable { case pre, regular, post, closed }

    public var price: Double
    public var currency: String
    /// The price that the day's change is measured from.
    public var previousClose: Double?
    public var time: Date
    public var session: Session?

    public init(price: Double, currency: String, previousClose: Double? = nil, time: Date, session: Session? = nil) {
        self.price = price
        self.currency = currency
        self.previousClose = previousClose
        self.time = time
        self.session = session
    }
}

/// Daily closing prices.
public struct PriceHistory: Codable, Hashable, Sendable {
    public struct Split: Codable, Hashable, Sendable {
        public var day: Day
        /// New units per old unit: 10 for a ten-for-one split.
        public var ratio: Double

        public init(day: Day, ratio: Double) {
            self.day = day
            self.ratio = ratio
        }
    }

    public var currency: String
    /// Closes as feeds give them: every price before a split is divided by its ratio.
    public var closes: DaySeries
    public var splits: [Split]
    public var fetched: Date

    public init(currency: String, closes: DaySeries, splits: [Split] = [], fetched: Date) {
        self.currency = currency
        self.closes = closes
        self.splits = splits.filter { $0.ratio > 0 }.sorted { $0.day < $1.day }
        self.fetched = fetched
    }

    /// The price that was really paid on that day, before later splits.
    public func close(onOrBefore day: Day) -> Double? {
        closes.value(onOrBefore: day).map { $0 * splitFactor(after: day) }
    }

    /// Puts a price that was really paid on the same scale as `closes`.
    public func adjusted(_ price: Double, paidOn day: Day) -> Double { price / splitFactor(after: day) }

    func splitFactor(after day: Day) -> Double {
        splits.reduce(1) { $1.day > day ? $0 * $1.ratio : $0 }
    }
}

/// Every known price, by feed symbol.
public struct PriceBook: Codable, Hashable, Sendable {
    public var quotes: [String: Quote] = [:]
    public var histories: [String: PriceHistory] = [:]

    public init() {}
}

/// Euro exchange rates by day, plus the newest ones.
public struct RateTable: Codable, Hashable, Sendable {
    /// Units of a currency for one euro.
    public private(set) var daily: [String: DaySeries] = [:]
    public private(set) var live: [String: Double] = [:]

    public init() {}

    public var isEmpty: Bool { daily.isEmpty && live.isEmpty }

    /// The newest day in the central bank's rates, which start in 1999. Nil when that history was never loaded.
    public var lastBankDay: Day? {
        guard let dollars = daily["USD"], let first = dollars.first, first.day < Day(year: 2000, month: 1, day: 1) else { return nil }
        return dollars.last?.day
    }

    public mutating func merge(daily rates: [String: DaySeries]) {
        for (code, series) in rates { daily[code, default: DaySeries()].merge(series) }
    }

    public mutating func setLive(_ code: String, perEuro: Double) {
        guard perEuro.isFinite, perEuro > 0 else { return }
        live[code] = perEuro
    }

    /// Pass nil for the newest rate. Days before the first known rate use that first one.
    func perEuro(_ code: String, on day: Day?) -> Double? {
        if code == "EUR" { return 1 }
        let series = daily[code]
        guard let day else { return live[code] ?? series?.last?.value }
        return series?.value(onOrBefore: day) ?? series?.first?.value ?? live[code]
    }
}

/// Converts between currencies, stablecoins and coins.
public struct Converter: Sendable {
    public var rates: RateTable
    public var prices: PriceBook

    public init(rates: RateTable, prices: PriceBook) {
        self.rates = rates
        self.prices = prices
    }

    /// What one unit of `source` is worth in `target`. Nil when a rate is not known.
    public func rate(from source: String, to target: String, on day: Day? = nil) -> Double? {
        if source == target { return 1 }
        guard let from = euros(for: source, on: day), let to = euros(for: target, on: day), to > 0 else { return nil }
        return from / to
    }

    /// The value of one unit in euros.
    private func euros(for code: String, on day: Day?) -> Double? {
        if Currency.isFiat(code) { return rates.perEuro(code, on: day).map { 1 / $0 } }
        if let tracked = Currency.stablecoins[code] { return euros(for: tracked, on: day) }
        let symbol = CryptoDirectory.quoteSymbol(for: code)
        let dollars: Double?
        if let day {
            dollars = prices.histories[symbol]?.close(onOrBefore: day)
        } else {
            dollars = prices.quotes[symbol]?.price ?? prices.histories[symbol]?.closes.last?.value
        }
        guard let dollars, let dollar = euros(for: "USD", on: day) else { return nil }
        return dollars * dollar
    }
}
