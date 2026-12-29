import Foundation

/// A made-up portfolio with made-up prices, to try the app without entering anything.
public enum SampleData {
    /// How each price moves over the three years: where it starts, where it ends and how much it swings in a year.
    struct Path {
        var symbol: String
        var currency: String
        var start: Double
        var end: Double
        var swing: Double
        var tradesEveryDay = false
    }

    static let paths = [
        Path(symbol: "VWCE.DE", currency: "EUR", start: 101, end: 148.62, swing: 0.13),
        Path(symbol: "AAPL", currency: "USD", start: 172, end: 262.40, swing: 0.27),
        Path(symbol: "MSFT", currency: "USD", start: 355, end: 498.15, swing: 0.24),
        Path(symbol: "NVDA", currency: "USD", start: 46, end: 183.20, swing: 0.45),
        Path(symbol: "ASML.AS", currency: "EUR", start: 640, end: 921.40, swing: 0.34),
        Path(symbol: "KO", currency: "USD", start: 58.5, end: 70.85, swing: 0.14),
        Path(symbol: "0P0000SAMPLE", currency: "EUR", start: 38, end: 52.17, swing: 0.12),
        Path(symbol: "BTC-USD", currency: "USD", start: 41_000, end: 96_850, swing: 0.5, tradesEveryDay: true),
        Path(symbol: "ETH-USD", currency: "USD", start: 2_200, end: 3_340, swing: 0.62, tradesEveryDay: true),
        Path(symbol: "SOL-USD", currency: "USD", start: 68, end: 171.30, swing: 0.8, tradesEveryDay: true),
    ]

    private static let length = 3 * 365

    // MARK: Prices

    public static func market(today: Day = Day(Date())) -> (prices: PriceBook, rates: RateTable) {
        var prices = PriceBook()
        for (index, path) in paths.enumerated() {
            let closes = series(from: path.start, to: path.end, swing: path.swing, seed: UInt64(index + 1), today: today, everyDay: path.tradesEveryDay)
            prices.histories[path.symbol] = PriceHistory(currency: path.currency, closes: closes, fetched: today.noon)
            prices.quotes[path.symbol] = Quote(
                price: path.end, currency: path.currency, previousClose: closes.value(onOrBefore: today.advanced(by: -1)), time: Date(), session: .regular)
        }
        var rates = RateTable()
        let levels: [(code: String, start: Double, end: Double)] = [
            ("USD", 1.08, 1.165), ("GBP", 0.862, 0.871), ("CHF", 0.955, 0.934), ("CZK", 24.6, 24.25), ("PLN", 4.36, 4.24), ("SEK", 11.3, 10.95),
            ("NOK", 11.5, 11.75), ("DKK", 7.455, 7.465), ("HUF", 382, 386), ("RON", 4.97, 5.09), ("CAD", 1.47, 1.61), ("AUD", 1.63, 1.76),
            ("JPY", 158, 176), ("TRY", 31.5, 49), ("HKD", 8.45, 9.05), ("SGD", 1.45, 1.5), ("NZD", 1.75, 1.99), ("ZAR", 20.4, 20.1),
        ]
        var daily: [String: DaySeries] = [:]
        for (index, level) in levels.enumerated() {
            daily[level.code] = series(from: level.start, to: level.end, swing: 0.05, seed: UInt64(100 + index), today: today, everyDay: false)
        }
        rates.merge(daily: daily)
        return (prices, rates)
    }

    /// A random walk that is pinned to both ends. The seed makes it the same every time.
    private static func series(from start: Double, to end: Double, swing: Double, seed: UInt64, today: Day, everyDay: Bool) -> DaySeries {
        var random = SeededRandom(seed: seed)
        var walk = [0.0]
        for _ in 0..<length { walk.append(walk[walk.count - 1] + random.normal() * swing / 365.0.squareRoot()) }
        let points = (0...length).compactMap { index -> (day: Day, value: Double)? in
            let day = today.advanced(by: index - length)
            guard everyDay || !day.isWeekend || index == length else { return nil }
            let share = Double(index) / Double(length)
            return (day, exp(log(start) + share * log(end / start) + walk[index] - share * walk[length]))
        }
        return DaySeries(points)
    }

    // MARK: Portfolio

    public static func library(today: Day = Day(Date())) -> Library {
        let (prices, rates) = market(today: today)
        let converter = Converter(rates: rates, prices: prices)
        var library = Library()

        let broker = Account(name: "Trading 212", kind: .brokerage, institution: "Trading 212", currency: "EUR", cashPolicy: .followsTransactions)
        let shares = Account(name: "Revolut Stocks", kind: .brokerage, institution: "Revolut", currency: "USD", cashPolicy: .followsTransactions)
        let wallet = Account(name: "Kraken", kind: .crypto, institution: "Kraken", currency: "EUR", cashPolicy: .followsTransactions)
        let bank = Account(name: "Everyday account", kind: .bank, institution: "Revolut", currency: "EUR")
        let savings = Account(name: "Rainy day savings", kind: .savings, currency: "EUR")
        library.accounts = [broker, shares, wallet, bank, savings]

        func instrument(_ kind: AssetClass, _ symbol: String, _ name: String, _ currency: String, _ quote: String, _ isin: String? = nil) -> Instrument {
            let item = Instrument(assetClass: kind, symbol: symbol, name: name, isin: isin, currency: currency, quoteSymbol: quote)
            library.instruments.append(item)
            return item
        }
        let world = instrument(.etf, "VWCE", "Vanguard FTSE All-World UCITS ETF", "EUR", "VWCE.DE", "IE00BK5BQT80")
        let asml = instrument(.stock, "ASML", "ASML Holding", "EUR", "ASML.AS", "NL0010273215")
        let fund = instrument(.fund, "GLOBAL", "Sample Global Bond Fund", "EUR", "0P0000SAMPLE")
        let apple = instrument(.stock, "AAPL", "Apple", "USD", "AAPL", "US0378331005")
        let microsoft = instrument(.stock, "MSFT", "Microsoft", "USD", "MSFT", "US5949181045")
        let nvidia = instrument(.stock, "NVDA", "NVIDIA", "USD", "NVDA", "US67066G1040")
        let cola = instrument(.stock, "KO", "Coca-Cola", "USD", "KO", "US1912161007")
        let bitcoin = instrument(.crypto, "BTC", "Bitcoin", "USD", "BTC-USD")
        let ether = instrument(.crypto, "ETH", "Ethereum", "USD", "ETH-USD")
        let solana = instrument(.crypto, "SOL", "Solana", "USD", "SOL-USD")

        func price(_ item: Instrument, _ day: Day, in currency: String) -> Double {
            let close = prices.histories[item.quoteSymbol ?? ""]?.close(onOrBefore: day) ?? 0
            return close * (converter.rate(from: item.currency, to: currency, on: day) ?? 1)
        }
        func trade(_ kind: Transaction.Kind, _ item: Instrument, _ account: Account, _ day: Day, value: Double? = nil, units: Double? = nil, fee: Decimal = 0) {
            let unit = price(item, day, in: account.currency)
            let quoted = item.shownCurrency(own: account.currency)
            let places = item.assetClass == .crypto ? 6 : 4
            let quantity = Decimal(measured: units ?? (value ?? 0) / unit).rounded(places)
            library.transactions.append(
                Transaction(
                    accountID: account.id, instrumentID: item.id, kind: kind, date: day.start.addingTimeInterval(14.6 * 3600), quantity: quantity,
                    price: Decimal(measured: price(item, day, in: quoted)).rounded(2), priceCurrency: quoted,
                    amount: Decimal(measured: quantity.doubleValue * unit).rounded(2), fee: fee, currency: account.currency))
        }
        func cash(_ kind: Transaction.Kind, _ account: Account, _ day: Day, _ amount: Double, _ item: Instrument? = nil, tax: Double = 0) {
            library.transactions.append(
                Transaction(
                    accountID: account.id, instrumentID: item?.id, kind: kind, date: day.start.addingTimeInterval(9 * 3600),
                    amount: Decimal(measured: amount).rounded(2), tax: Decimal(measured: tax).rounded(2), currency: account.currency))
        }

        let first = today.advanced(by: 20 - length)
        cash(.deposit, broker, first, 5200)
        cash(.deposit, shares, first, 6400)
        cash(.deposit, wallet, first, 2500)
        trade(.buy, world, broker, first.advanced(by: 2), value: 2400)
        trade(.buy, asml, broker, first.advanced(by: 3), value: 1300)
        trade(.buy, fund, broker, first.advanced(by: 4), value: 1200)
        trade(.buy, apple, shares, first.advanced(by: 2), value: 2100, fee: 1)
        trade(.buy, microsoft, shares, first.advanced(by: 2), value: 1800, fee: 1)
        trade(.buy, nvidia, shares, first.advanced(by: 9), value: 1100, fee: 1)
        trade(.buy, cola, shares, first.advanced(by: 9), value: 1200, fee: 1)
        trade(.buy, bitcoin, wallet, first.advanced(by: 5), value: 1500, fee: 4)
        trade(.buy, ether, wallet, first.advanced(by: 5), value: 700, fee: 2)

        for month in 1..<35 {
            let day = first.advanced(by: month * 30 + 3)
            cash(.deposit, broker, day.advanced(by: -1), 450)
            trade(.buy, world, broker, day, value: 400)
            if month % 4 == 0 { trade(.buy, fund, broker, day, value: 180) }
            cash(.deposit, wallet, day.advanced(by: -1), 100)
            trade(.buy, bitcoin, wallet, day, value: 90, fee: Decimal(string: "0.36")!)
            if month % 6 == 0 {
                cash(.deposit, shares, day.advanced(by: -1), 650)
                trade(.buy, [apple, microsoft, nvidia][month / 6 % 3], shares, day, value: 600, fee: 1)
            }
            if month % 3 == 1 {
                let paid = day.advanced(by: 9)
                for (item, perShare) in [(apple, 0.25), (microsoft, 0.79), (cola, 0.49)] {
                    let held = library.transactions.filter { $0.instrumentID == item.id && $0.kind == .buy }.reduce(0) { $0 + $1.quantity.doubleValue }
                    cash(.dividend, shares, paid, held * perShare, item, tax: held * perShare * 0.15)
                }
            }
        }
        trade(.buy, solana, wallet, first.advanced(by: 210), value: 300, fee: 1)
        trade(.sell, nvidia, shares, first.advanced(by: 700), units: 6, fee: 1)

        for month in 0..<36 {
            let day = first.advanced(by: month * 30 - 15)
            guard day <= today else { break }
            let step = Double(month)
            library.balances.append(
                BalanceEntry(accountID: bank.id, date: day.noon, amount: Decimal(measured: 2100 + step * 38 + sin(step * 1.7) * 420).rounded(2), currency: "EUR"))
            library.balances.append(
                BalanceEntry(accountID: savings.id, date: day.noon, amount: Decimal(measured: 6000 + step * 215 + step * step * 1.1).rounded(2), currency: "EUR"))
        }
        library.transactions.sort { $0.date < $1.date }
        return library
    }
}

/// SplitMix64: small, quick and the same on every machine.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// The bell curve, by Box and Muller.
    mutating func normal() -> Double {
        let radius = (-2 * log(Double.random(in: Double.leastNonzeroMagnitude..<1, using: &self))).squareRoot()
        return radius * cos(2 * .pi * Double.random(in: 0..<1, using: &self))
    }
}
