import Foundation

/// Single requests to the price services.
public struct MarketClient: Sendable {
    let transport: any MarketTransport
    private let pace: Pace

    /// - Parameter spacing: the least time between two requests, to stay a polite guest.
    public init(transport: any MarketTransport = NetworkTransport(), spacing: Duration = .milliseconds(250)) {
        self.transport = transport
        pace = Pace(spacing: spacing)
    }

    /// Hands out moments at which a request may start.
    private actor Pace {
        private let spacing: Duration
        private var next = ContinuousClock.now

        init(spacing: Duration) { self.spacing = spacing }

        func turn() async throws {
            let slot = max(ContinuousClock.now, next)
            next = slot + spacing
            try await Task.sleep(until: slot)
        }
    }

    private func get(_ host: String, _ path: String, _ items: [URLQueryItem] = []) async throws -> Data {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        if !items.isEmpty { components.queryItems = items }
        guard let url = components.url else { throw MarketError.unknownSymbol }
        try await pace.turn()
        return try await transport.get(url)
    }

    /// What a price service knows about one symbol.
    public struct Listing: Sendable {
        public var symbol: String
        public var name: String?
        public var exchange: String?
        public var assetClass: AssetClass?
        public var quote: Quote
        public var history: PriceHistory
        var unit: String

        init(_ chart: YahooFeed.Chart) {
            symbol = chart.symbol
            name = chart.name
            exchange = chart.exchange
            assetClass = chart.assetClass
            quote = chart.quote
            history = chart.history
            unit = chart.unit
        }
    }

    /// The newest price, with daily closes since `start` when it is given.
    public func listing(_ symbol: String, since start: Day? = nil, now: Date = Date()) async throws -> Listing {
        var items = [URLQueryItem(name: "interval", value: "1d")]
        if let start {
            // A week extra, so that there is a close before a first day that falls on a holiday.
            items += [
                URLQueryItem(name: "period1", value: String(Int(start.advanced(by: -7).start.timeIntervalSince1970))),
                URLQueryItem(name: "period2", value: String(Int(now.timeIntervalSince1970) + 86_400)),
                URLQueryItem(name: "events", value: "split"),
            ]
        } else {
            items.append(URLQueryItem(name: "range", value: "5d"))
        }
        return Listing(try YahooFeed.chart(from: try await get("query1.finance.yahoo.com", "/v8/finance/chart/" + symbol, items), now: now))
    }

    /// An exchange rate that is needed before the daily rates have arrived. Pass nil for the newest one.
    func rate(from source: String, to target: String, on day: Day?) async throws -> Double? {
        guard let from = try await perEuro(source, on: day), let to = try await perEuro(target, on: day), from > 0 else { return nil }
        return to / from
    }

    private func perEuro(_ code: String, on day: Day?) async throws -> Double? {
        if code == "EUR" { return 1 }
        let listing = try await listing("EUR\(code)=X", since: day)
        guard let day else { return listing.quote.price }
        return listing.history.close(onOrBefore: day)
    }

    public func search(_ text: String) async throws -> [SearchResult] {
        let items = [
            URLQueryItem(name: "q", value: text), URLQueryItem(name: "quotesCount", value: "12"), URLQueryItem(name: "newsCount", value: "0"),
            URLQueryItem(name: "listsCount", value: "0"),
        ]
        return try YahooFeed.searchResults(from: try await get("query1.finance.yahoo.com", "/v1/finance/search", items))
    }

    /// Central bank rates: everything since 1999, or only the last 90 days.
    public func dailyRates(full: Bool) async throws -> [String: DaySeries] {
        let data = try await get("www.ecb.europa.eu", "/stats/eurofxref/" + (full ? "eurofxref-hist.zip" : "eurofxref-hist-90d.xml"))
        return full ? try CentralBankRates.history(fromArchive: data) : try CentralBankRates.recent(fromXML: data)
    }

    // MARK: Matching

    /// Finds the price feed for something a statement named only by ISIN, ticker or name.
    ///
    /// The same letters can mean different companies in different places. A match therefore has to cost about
    /// the same on the day it was traded, and without a trade to compare it has to be in the right currency.
    /// Many funds have the same name but another price, so a name alone is not enough.
    public func resolve(
        _ instrument: Instrument, trades: [Transaction], rates: RateTable = RateTable(), now: Date = Date()
    ) async throws -> Listing? {
        let first = trades.map { Day($0.date) }.min()
        let paid = trades.compactMap(\.tradePrice).max { $0.date < $1.date }
        // An ISIN names one share only, wherever it is listed.
        let certain = try await symbols(byISINOf: instrument)
        var candidates = certain + (try await symbols(byTickerOf: instrument))
        let hasOnlyName = candidates.isEmpty && instrument.symbol.isEmpty && !instrument.name.isEmpty
        if hasOnlyName { candidates = try await search(instrument.name).map(\.quoteSymbol) }
        var seen: Set<String> = []
        var fallback: Listing?
        for symbol in candidates.filter({ seen.insert($0).inserted }).prefix(8) {
            let listing: Listing
            do { listing = try await self.listing(symbol, since: first ?? Day(now).advanced(by: -30), now: now) }
            catch MarketError.unknownSymbol, MarketError.noPrice, MarketError.badResponse { continue }

            let isSameCurrency = listing.quote.currency == instrument.currency
            let isLikely = !hasOnlyName && (isSameCurrency || certain.contains(symbol))
            let tolerance = hasOnlyName ? 1.05 : isLikely ? 1.4 : 1.15
            guard try await costsTheSame(listing, as: paid, within: tolerance, rates) ?? isLikely else { continue }
            if isSameCurrency { return listing }
            // The same share listed in another currency still gives the right value after conversion.
            if fallback == nil { fallback = listing }
        }
        return fallback
    }

    private func symbols(byISINOf instrument: Instrument) async throws -> [String] {
        var symbols: [String] = []
        if let known = instrument.quoteSymbol { symbols.append(known) }
        if let isin = instrument.isin { symbols += try await search(isin).map(\.quoteSymbol) }
        return symbols
    }

    private func symbols(byTickerOf instrument: Instrument) async throws -> [String] {
        guard !instrument.symbol.isEmpty else { return [] }
        if instrument.assetClass == .crypto {
            // The ticker of a coin is often the ticker of a share as well.
            return try await search(instrument.symbol).filter { $0.assetClass == .crypto && $0.symbol == instrument.symbol }.map(\.quoteSymbol)
        }
        // Classes of shares are written "BRK.B" or "BRK B" by brokers and "BRK-B" by the feed.
        let plain = String(instrument.symbol.map { $0 == "." || $0 == " " ? "-" : $0 })
        let exact = try await search(instrument.symbol).map(\.quoteSymbol).filter { $0 == plain || $0.hasPrefix(plain + ".") }
        var symbols = instrument.currency == "USD" ? [plain] : []
        symbols += exact.sorted { Self.rank($0, instrument.currency) < Self.rank($1, instrument.currency) }
        if exact.isEmpty { symbols += Self.suffixes[instrument.currency, default: []].prefix(3).map { plain + $0 } }
        return symbols
    }

    private static func rank(_ symbol: String, _ currency: String) -> Int {
        suffixes[currency, default: [""]].firstIndex { $0.isEmpty ? !symbol.contains(".") : symbol.hasSuffix($0) } ?? 99
    }

    /// Exchanges by currency, the largest first.
    private static let suffixes: [String: [String]] = [
        "USD": [""], "EUR": [".DE", ".AS", ".PA", ".MI", ".MC", ".BR", ".LS", ".HE", ".VI", ".IR", ".F"], "GBP": [".L"], "CHF": [".SW"],
        "SEK": [".ST"], "DKK": [".CO"], "NOK": [".OL"], "PLN": [".WA"], "CZK": [".PR"], "HUF": [".BD"], "CAD": [".TO", ".V"], "AUD": [".AX"],
        "JPY": [".T"], "HKD": [".HK"], "RON": [".RO"],
    ]

    /// What a listing is most likely priced in, going by its exchange. The price itself has the last word.
    public static func usualCurrency(of symbol: String) -> String {
        guard let dot = symbol.lastIndex(of: ".") else { return "USD" }
        return suffixes.first { $0.value.contains(String(symbol[dot...])) }?.key ?? "USD"
    }

    /// Compares with the close on the day of a trade. Nil when there is nothing to compare.
    private func costsTheSame(_ listing: Listing, as paid: Position.TradePrice?, within factor: Double, _ rates: RateTable) async throws -> Bool? {
        guard let paid else { return nil }
        let day = Day(paid.date)
        let history = listing.history
        guard let close = history.closes.value(onOrBefore: day), close > 0,
            let rate = try await knownRate(from: paid.currency, to: history.currency, on: day, rates)
        else { return nil }
        // Some statements list old trades as they would be after a later split.
        return [history.splitFactor(after: day), 1].contains { abs(log(paid.value * rate / (close * $0))) < log(factor) }
    }

    private func knownRate(from source: String, to target: String, on day: Day, _ rates: RateTable) async throws -> Double? {
        if source == target { return 1 }
        if let from = rates.perEuro(source, on: day), let to = rates.perEuro(target, on: day) { return to / from }
        do { return try await rate(from: source, to: target, on: day) }
        catch MarketError.unknownSymbol, MarketError.noPrice, MarketError.badResponse { return nil }
    }
}
