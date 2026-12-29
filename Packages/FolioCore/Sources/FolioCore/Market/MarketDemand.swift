import Foundation

/// Which prices and exchange rates a library needs.
public struct MarketDemand: Hashable, Sendable {
    /// Held right now, so worth following live.
    public var live: Set<String> = []
    /// Everything ever held, with the first day that matters.
    public var history: [String: Day] = [:]
    /// Currencies other than the euro.
    public var currencies: Set<String> = []

    public init() {}

    public init(library: Library, positions: PositionLedger, baseCurrency: String) {
        var codes: Set<String> = [baseCurrency]
        for account in library.accounts { codes.insert(account.currency) }
        for balance in library.balances { codes.insert(balance.currency) }

        var firstDays: [UUID: Day] = [:]
        for transaction in library.transactions {
            codes.insert(transaction.currency)
            if let code = transaction.priceCurrency { codes.insert(code) }
            let day = Day(transaction.date)
            if let id = transaction.instrumentID { firstDays[id] = min(firstDays[id] ?? day, day) }
            // A trade paid in another coin needs that coin's price on the day.
            if !Currency.isCashLike(transaction.currency) { need(CryptoDirectory.quoteSymbol(for: transaction.currency), from: day) }
        }
        for instrument in library.instruments {
            codes.insert(instrument.currency)
            guard let symbol = instrument.quoteSymbol, let first = firstDays[instrument.id] else { continue }
            need(symbol, from: first)
            if positions.positions[instrument.id]?.quantity ?? 0 > 0 { live.insert(symbol) }
        }
        currencies = Set(codes.compactMap { Currency.isFiat($0) ? $0 : Currency.stablecoins[$0] }).union(["USD"])
        currencies.remove("EUR")
    }

    private mutating func need(_ symbol: String, from day: Day) {
        history[symbol] = min(history[symbol] ?? day, day)
    }
}
