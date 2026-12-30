import Foundation

/// One instrument with its value. Money is in the main currency.
public struct Holding: Identifiable, Sendable {
    public enum PriceSource: Sendable {
        /// From a price feed.
        case live
        /// The last closing price.
        case close
        /// Typed in by hand.
        case manual
        /// The price of the last trade, because nothing better is known.
        case lastTrade
        case none
    }

    public var instrument: Instrument
    public var position: Position
    /// Per unit, in `priceCurrency`.
    public var price: Double?
    public var priceCurrency: String
    public var priceSource: PriceSource
    public var priceDate: Date?
    public var session: Quote.Session?
    public var value: Double?
    public var dayChange: Double?
    /// As a fraction: 0.05 is five percent.
    public var dayChangeRatio: Double?

    public var id: UUID { instrument.id }

    public var unrealizedGain: Double? {
        guard let value, position.isCostKnown else { return nil }
        return value - position.cost
    }

    public var unrealizedRatio: Double? {
        guard let unrealizedGain, position.cost > 0 else { return nil }
        return unrealizedGain / position.cost
    }

    /// Everything it has earned so far, sold units and dividends included.
    public var totalGain: Double? {
        unrealizedGain.map { $0 + position.realizedGain + position.income - position.fees }
    }
}

public struct CashLine: Identifiable, Sendable {
    public var key: CashLedger.Key
    public var amount: Decimal
    public var value: Double?

    public var id: CashLedger.Key { key }
}

public struct AccountSummary: Identifiable, Sendable {
    public var account: Account
    public var investments: Double
    public var cash: Double
    public var cashLines: [CashLine]
    public var isCashIncomplete: Bool
    /// True while a price or an exchange rate for something in it is missing.
    public var isPartial = false

    public var id: UUID { account.id }
    public var total: Double { investments + cash }
    /// Nil instead of zero while nothing in it has a price.
    public var knownTotal: Double? { isPartial && total == 0 ? nil : total }
}

/// Everything the main screens show, worked out for one moment.
public struct Portfolio: Sendable {
    public var baseCurrency: String
    public var holdings: [Holding] = []
    /// Instruments that are sold out but have a result to show.
    public var closed: [Holding] = []
    public var accounts: [AccountSummary] = []
    public var investments: Double = 0
    public var cash: Double = 0
    /// Cost of the holdings whose value and cost are both known.
    public var cost: Double = 0
    public var unrealizedGain: Double = 0
    public var realizedGain: Double = 0
    /// Dividends and interest after tax.
    public var income: Double = 0
    public var fees: Double = 0
    public var dayChange: Double = 0
    /// Holdings and cash left out of the totals because a price or an exchange rate is missing.
    public var unpriced: [String] = []

    public var netWorth: Double { investments + cash }
    /// True while nothing has a price, for example right after the first import.
    public var isUnknown: Bool { !unpriced.isEmpty && netWorth == 0 }
    public var totalGain: Double { unrealizedGain + realizedGain + income - fees }
    public var unrealizedRatio: Double? { cost > 0 ? unrealizedGain / cost : nil }
    public var dayChangeRatio: Double? {
        let before = investments - dayChange
        return before > 0 ? dayChange / before : nil
    }

    public static let empty = Portfolio(baseCurrency: "EUR")

    private init(baseCurrency: String) { self.baseCurrency = baseCurrency }

    public init(
        library: Library, positions: PositionLedger, cash ledger: CashLedger, converter: Converter, baseCurrency: String
    ) {
        self.init(baseCurrency: baseCurrency)
        var investmentsByAccount: [UUID: Double] = [:]
        var partial: Set<UUID> = []

        for instrument in library.instruments {
            guard let position = positions.positions[instrument.id] else { continue }
            let holding = Self.value(instrument, position, converter, baseCurrency)
            realizedGain += position.realizedGain
            income += position.income
            fees += position.fees

            if position.quantity <= 0 || Self.isDust(holding) {
                if position.realizedGain != 0 || position.income != 0 || position.lastDate != nil { closed.append(holding) }
                continue
            }
            holdings.append(holding)
            guard let value = holding.value else {
                unpriced.append(instrument.symbol.isEmpty ? instrument.name : instrument.symbol)
                partial.formUnion(position.accounts.keys)
                continue
            }
            investments += value
            dayChange += holding.dayChange ?? 0
            if let gain = holding.unrealizedGain {
                unrealizedGain += gain
                cost += position.cost
            }
            for (account, share) in position.accounts {
                investmentsByAccount[account, default: 0] += value * (share.quantity / position.quantity).doubleValue
            }
        }
        holdings.sort { ($0.value ?? 0, $1.instrument.symbol) > ($1.value ?? 0, $0.instrument.symbol) }
        closed.sort { ($0.position.lastDate ?? .distantPast) > ($1.position.lastDate ?? .distantPast) }

        addLooseIncome(library, converter)
        addAccounts(library, ledger, converter, investmentsByAccount, partial)
    }

    /// Interest and fees that belong to an account and not to a holding.
    private mutating func addLooseIncome(_ library: Library, _ converter: Converter) {
        for transaction in library.transactions where transaction.instrumentID == nil {
            guard [.interest, .fee, .tax, .dividend].contains(transaction.kind),
                let rate = converter.rate(from: transaction.currency, to: baseCurrency, on: Day(transaction.date))
            else { continue }
            let amount = transaction.cashEffect.doubleValue * rate
            if transaction.kind == .fee { fees -= amount } else { income += amount }
        }
    }

    private mutating func addAccounts(
        _ library: Library, _ ledger: CashLedger, _ converter: Converter, _ investmentsByAccount: [UUID: Double], _ partial: Set<UUID>
    ) {
        let lines = Dictionary(grouping: ledger.amounts.filter { $0.value != 0 }) { $0.key.accountID }
        for account in library.accounts {
            let cashLines = (lines[account.id] ?? []).map { key, amount in
                CashLine(
                    key: key, amount: amount,
                    value: converter.rate(from: key.currency, to: baseCurrency).map { amount.doubleValue * $0 })
            }.sorted { (abs($0.value ?? 0), $1.key.currency) > (abs($1.value ?? 0), $0.key.currency) }
            for line in cashLines where line.value == nil { unpriced.append(line.key.currency) }
            let total = cashLines.reduce(0) { $0 + ($1.value ?? 0) }
            cash += total
            accounts.append(
                AccountSummary(
                    account: account, investments: investmentsByAccount[account.id] ?? 0, cash: total, cashLines: cashLines,
                    isCashIncomplete: ledger.incomplete.contains(account.id),
                    isPartial: partial.contains(account.id) || cashLines.contains { $0.value == nil }))
        }
    }

    /// Crumbs left behind by rounding are not holdings.
    private static func isDust(_ holding: Holding) -> Bool {
        let quantity = holding.position.quantity.doubleValue
        if let value = holding.value { return value < 0.01 && quantity < 0.0001 }
        return quantity < 0.000_000_1
    }

    static func value(_ instrument: Instrument, _ position: Position, _ converter: Converter, _ base: String) -> Holding {
        var holding = Holding(
            instrument: instrument, position: position, price: nil, priceCurrency: instrument.currency, priceSource: .none)
        var previousClose: Double?

        if let symbol = instrument.quoteSymbol, let quote = converter.prices.quotes[symbol] {
            holding.price = quote.price
            holding.priceCurrency = quote.currency
            holding.priceDate = quote.time
            holding.priceSource = .live
            holding.session = quote.session
            previousClose = quote.previousClose
        } else if let symbol = instrument.quoteSymbol, let history = converter.prices.histories[symbol], let last = history.closes.last {
            holding.price = last.value
            holding.priceCurrency = history.currency
            holding.priceDate = last.day.noon
            holding.priceSource = .close
        } else if instrument.isPricedByHand, let manual = instrument.latestManualPrice, manual.date >= position.lastTrade?.date ?? .distantPast {
            holding.price = manual.price.doubleValue
            holding.priceDate = manual.date
            holding.priceSource = .manual
        } else if let tracked = Currency.stablecoins[instrument.symbol], instrument.assetClass == .crypto {
            holding.price = 1
            holding.priceCurrency = tracked
            holding.priceSource = .close
        } else if let trade = position.lastTrade {
            holding.price = trade.value
            holding.priceCurrency = trade.currency
            holding.priceDate = trade.date
            holding.priceSource = .lastTrade
        }

        let shown = instrument.shownCurrency(own: base)
        if instrument.assetClass == .crypto, let price = holding.price, let rate = converter.rate(from: holding.priceCurrency, to: shown) {
            holding.price = price * rate
            holding.priceCurrency = shown
            previousClose = previousClose.map { $0 * rate }
        }

        if let price = holding.price, let rate = converter.rate(from: holding.priceCurrency, to: base) {
            let quantity = position.quantity.doubleValue
            holding.value = quantity * price * rate
            if let previousClose, previousClose > 0 {
                holding.dayChange = quantity * (price - previousClose) * rate
                holding.dayChangeRatio = price / previousClose - 1
            }
        }
        return holding
    }
}
