import Foundation

/// The value of everything at the end of one day, in the main currency.
public struct HistoryPoint: Identifiable, Hashable, Sendable {
    public var day: Day
    public var investments: Double
    public var cash: Double
    /// What was paid for the units held on that day.
    public var invested: Double
    /// Profit from sales and income up to that day, less fees.
    public var earned: Double

    public var id: Day { day }
    public var netWorth: Double { investments + cash }
    /// Everything the investments have made so far, whether it was sold or not.
    public var gain: Double { investments - invested + earned }

    public init(day: Day, investments: Double, cash: Double, invested: Double, earned: Double = 0) {
        self.day = day
        self.investments = investments
        self.cash = cash
        self.invested = invested
        self.earned = earned
    }
}

public enum PortfolioHistory {
    /// Values every day from the first transaction or balance up to `today`.
    public static func build(
        library: Library, positions: PositionLedger, cash: CashLedger, converter: Converter, baseCurrency: String, today: Day
    ) -> [HistoryPoint] {
        let starts = positions.steps.values.compactMap(\.first?.day) + cash.steps.values.compactMap(\.first?.day)
        guard let first = starts.min(), first <= today else { return [] }
        let count = first.distance(to: today) + 1
        var investments = [Double](repeating: 0, count: count)
        var invested = investments
        var earned = investments
        var money = investments
        var rates = RateCache(converter: converter, base: baseCurrency)

        for instrument in library.instruments {
            guard let steps = positions.steps[instrument.id], let start = steps.first?.day else { continue }
            let history = instrument.quoteSymbol.flatMap { converter.prices.histories[$0] }
            let manual = instrument.isPricedByHand ? instrument.manualPrices.sorted { $0.date < $1.date } : []
            var next = 0
            var current = steps[0]
            for day in start...max(start, today) {
                while next < steps.count, steps[next].day <= day {
                    current = steps[next]
                    next += 1
                }
                let index = first.distance(to: day)
                guard index < count else { break }
                invested[index] += current.cost
                earned[index] += current.earned
                guard current.quantity > 0 else { continue }

                var price: (value: Double, currency: String)?
                if let history, let close = history.close(onOrBefore: day) {
                    price = (close, history.currency)
                } else if let known = manual.last(where: { Day($0.date) <= day }), known.date >= current.tradePrice?.date ?? .distantPast {
                    price = (known.price.doubleValue, instrument.currency)
                } else if let trade = current.tradePrice {
                    price = (trade.value, trade.currency)
                }
                guard let price, let rate = rates.rate(price.currency, on: day) else { continue }
                investments[index] += current.quantity * price.value * rate
            }
        }

        for (key, steps) in cash.steps {
            var next = 0
            var amount = 0.0
            for day in steps[0].day...max(steps[0].day, today) {
                while next < steps.count, steps[next].day <= day {
                    amount = steps[next].amount
                    next += 1
                }
                let index = first.distance(to: day)
                guard index < count else { break }
                guard amount != 0, let rate = rates.rate(key.currency, on: day) else { continue }
                money[index] += amount * rate
            }
        }

        return (0..<count).map { index in
            HistoryPoint(
                day: first.advanced(by: index), investments: investments[index], cash: money[index], invested: invested[index],
                earned: earned[index])
        }
    }

    /// Rates are asked for once per currency and day.
    private struct RateCache {
        let converter: Converter
        let base: String
        var known: [String: [Day: Double?]] = [:]

        init(converter: Converter, base: String) {
            self.converter = converter
            self.base = base
        }

        mutating func rate(_ currency: String, on day: Day) -> Double? {
            if currency == base { return 1 }
            if let hit = known[currency]?[day] { return hit }
            let rate = converter.rate(from: currency, to: base, on: day)
            known[currency, default: [:]][day] = .some(rate)
            return rate
        }
    }
}

/// A share split that the price feed knows about and the transactions do not.
public struct MissingSplit: Identifiable, Hashable, Sendable {
    public var instrumentID: UUID
    public var day: Day
    public var ratio: Double
    public var accounts: [UUID]

    public var id: String { "\(instrumentID)-\(day.index)" }

    /// Looks for splits that happened while units were held. Without them the value would be far too low,
    /// because today's price is for the smaller, newer units.
    public static func find(in library: Library, prices: PriceBook) -> [MissingSplit] {
        var result: [MissingSplit] = []
        let groups = Dictionary(grouping: library.transactions.filter { $0.instrumentID != nil }) { $0.instrumentID! }
        for instrument in library.instruments {
            guard let symbol = instrument.quoteSymbol, let history = prices.histories[symbol], !history.splits.isEmpty else { continue }
            let transactions = groups[instrument.id] ?? []
            for split in history.splits where split.ratio != 1 {
                let accounts = Set(transactions.map(\.accountID)).filter { account in
                    let own = transactions.filter { $0.accountID == account }
                    let held = units(own, before: split.day)
                    guard held > 0, !isAdjusted(own, for: split, history) else { return false }
                    return !own.contains { transaction in
                        let distance = abs(Day(transaction.date).distance(to: split.day))
                        // Some brokers swap the old shares for new ones under another number.
                        let isExchange = transaction.kind == .sell || transaction.kind == .transferOut
                        return transaction.kind == .split && distance <= 20 || isExchange && distance <= 1 && transaction.quantity == held
                    }
                }
                guard !accounts.isEmpty else { continue }
                result.append(
                    MissingSplit(
                        instrumentID: instrument.id, day: split.day, ratio: split.ratio,
                        accounts: accounts.sorted { $0.uuidString < $1.uuidString }))
            }
        }
        return result.sorted { $0.day < $1.day }
    }

    /// Some statements list old trades on today's scale. Their prices are then close to the ones of the feed,
    /// which divides everything before a split by its ratio.
    private static func isAdjusted(_ transactions: [Transaction], for split: PriceHistory.Split, _ history: PriceHistory) -> Bool {
        let trades = transactions.filter { ($0.kind == .buy || $0.kind == .sell) && Day($0.date) < split.day && $0.priceCurrency == history.currency }
        guard let trade = trades.max(by: { $0.date < $1.date }), let price = trade.price?.doubleValue, price > 0,
            let close = history.closes.value(onOrBefore: Day(trade.date)), close > 0
        else { return false }
        let factor = history.splitFactor(after: Day(trade.date))
        return abs(log(price / close)) < abs(log(price / (close * factor)))
    }

    private static func units(_ transactions: [Transaction], before day: Day) -> Decimal {
        transactions.filter { Day($0.date) < day }.sorted { $0.date < $1.date }.reduce(0) { units, transaction in
            switch transaction.kind {
            case .buy, .reward, .transferIn: units + transaction.quantity
            case .sell, .transferOut: max(0, units - transaction.quantity)
            case .split: transaction.splitRatio.map { units * $0 } ?? units + transaction.quantity
            default: units
            }
        }
    }

    public func transactions(currency: String) -> [Transaction] {
        accounts.map { account in
            Transaction(
                accountID: account, instrumentID: instrumentID, kind: .split, date: day.start, currency: currency,
                splitRatio: Decimal(measured: ratio), note: "Added from price data")
        }
    }
}
