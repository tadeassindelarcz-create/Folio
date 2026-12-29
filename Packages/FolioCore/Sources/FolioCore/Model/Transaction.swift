import Foundation

public struct Transaction: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case buy, sell, dividend, interest, reward, deposit, withdrawal, transferIn, transferOut, split, fee, tax

        public var title: String {
            switch self {
            case .buy: "Buy"
            case .sell: "Sell"
            case .dividend: "Dividend"
            case .interest: "Interest"
            case .reward: "Reward"
            case .deposit: "Deposit"
            case .withdrawal: "Withdrawal"
            case .transferIn: "Transfer in"
            case .transferOut: "Transfer out"
            case .split: "Split"
            case .fee: "Fee"
            case .tax: "Tax"
            }
        }

        /// Kinds that change how many units are held.
        public var movesUnits: Bool {
            switch self {
            case .buy, .sell, .reward, .transferIn, .transferOut, .split: true
            default: false
            }
        }

        /// At the same moment, units come in before they go out.
        var processingRank: Int {
            switch self {
            case .deposit, .transferIn: 0
            case .buy, .reward: 1
            case .split: 2
            case .sell, .transferOut: 3
            default: 4
            }
        }
    }

    public var id: UUID
    public var accountID: UUID
    public var instrumentID: UUID?
    public var kind: Kind
    public var date: Date
    /// Units moved, always positive. For a split it is the change in units and may be negative.
    @Exact public var quantity: Decimal
    /// Price per unit, in `priceCurrency`. Shown to the user; `amount` is what counts.
    @ExactOptional public var price: Decimal?
    public var priceCurrency: String?
    /// Value before fees and taxes, in `currency`. Nil when the statement gives no value.
    @ExactOptional public var amount: Decimal?
    @Exact public var fee: Decimal
    @Exact public var tax: Decimal
    public var currency: String
    /// New units per old unit. When set, a split uses it instead of `quantity`.
    @ExactOptional public var splitRatio: Decimal?
    public var note: String
    /// The broker's own reference, used to recognise a row that was imported before.
    public var externalID: String?
    public var importID: UUID?

    public init(
        id: UUID = UUID(), accountID: UUID, instrumentID: UUID? = nil, kind: Kind, date: Date,
        quantity: Decimal = 0, price: Decimal? = nil, priceCurrency: String? = nil, amount: Decimal? = nil,
        fee: Decimal = 0, tax: Decimal = 0, currency: String, splitRatio: Decimal? = nil,
        note: String = "", externalID: String? = nil, importID: UUID? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.instrumentID = instrumentID
        self.kind = kind
        self.date = date
        self._quantity = Exact(wrappedValue: quantity)
        self._price = ExactOptional(wrappedValue: price)
        self.priceCurrency = priceCurrency
        self._amount = ExactOptional(wrappedValue: amount)
        self._fee = Exact(wrappedValue: fee)
        self._tax = Exact(wrappedValue: tax)
        self.currency = currency
        self._splitRatio = ExactOptional(wrappedValue: splitRatio)
        self.note = note
        self.externalID = externalID
        self.importID = importID
    }

    /// `amount`, or quantity times price when both are in the same currency.
    public var grossAmount: Decimal? {
        if let amount { return amount }
        guard let price, (priceCurrency ?? currency) == currency else { return nil }
        return price * quantity
    }

    /// What one unit cost. Nil for everything but trades.
    var tradePrice: Position.TradePrice? {
        guard kind == .buy || kind == .sell, quantity > 0 else { return nil }
        if let price, price > 0 { return .init(value: price.doubleValue, currency: priceCurrency ?? currency, date: date) }
        guard let amount = grossAmount, amount > 0 else { return nil }
        return .init(value: (amount / quantity).doubleValue, currency: currency, date: date)
    }

    /// The signed change to the account's cash, in `currency`.
    public var cashEffect: Decimal {
        let gross = grossAmount ?? 0
        switch kind {
        case .buy: return -(gross + fee + tax)
        case .sell, .dividend, .interest, .deposit: return gross - fee - tax
        case .withdrawal: return -(gross + fee + tax)
        case .fee, .tax: return quantity == 0 ? -gross : 0
        case .reward, .transferIn, .transferOut, .split: return 0
        }
    }
}
