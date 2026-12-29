import Foundation

/// A transaction while it is being typed in or changed.
public struct TransactionDraft: Equatable, Sendable {
    /// Which fields a kind of transaction needs.
    public enum Shape: Sendable {
        /// Units for money.
        case trade
        /// Units without money, such as staking rewards and transfers.
        case units
        /// Money without units, such as dividends.
        case money
        case split
    }

    public var kind: Transaction.Kind = .buy {
        didSet {
            // A deposit is in the account's currency. A trade starts out in the one that its price is in.
            if needsInstrument, !Self.needsInstrument(oldValue) { currency = priceCurrency }
        }
    }
    public var accountID: UUID?
    public var instrument: Instrument?
    public var date: Date
    public var quantity: Decimal?
    public var price: Decimal?
    public var priceCurrency: String
    /// The total paid or received, before fee and tax. For trades only when it is in another currency than the price.
    public var amount: Decimal?
    public var fee: Decimal?
    public var tax: Decimal?
    /// The currency of `amount`, `fee` and `tax`.
    public var currency: String
    public var splitRatio: Decimal?
    public var note = ""

    private var original: Transaction?

    public init(kind: Transaction.Kind = .buy, instrument: Instrument? = nil, accountID: UUID? = nil, currency: String, date: Date = Date()) {
        self.kind = kind
        self.accountID = accountID
        self.date = date
        priceCurrency = currency
        self.currency = currency
        if let instrument { choose(instrument, own: currency) }
    }

    public init(_ transaction: Transaction, instrument: Instrument?) {
        kind = transaction.kind
        accountID = transaction.accountID
        self.instrument = instrument
        date = transaction.date
        quantity = transaction.quantity == 0 ? nil : transaction.quantity
        price = transaction.price
        priceCurrency = transaction.priceCurrency ?? transaction.currency
        currency = transaction.currency
        fee = transaction.fee == 0 ? nil : transaction.fee
        tax = transaction.tax == 0 ? nil : transaction.tax
        splitRatio = transaction.splitRatio
        note = transaction.note
        original = transaction
        if Self.shape(of: transaction.kind) == .trade, price == nil, let gross = transaction.grossAmount, transaction.quantity > 0 {
            price = (gross / transaction.quantity).rounded(8)
            priceCurrency = currency
        }
        amount = Self.shape(of: transaction.kind) == .money || priceCurrency != currency ? transaction.grossAmount : nil
    }

    /// Sets the investment and the currency it is paid in, which for coins is the user's own.
    public mutating func choose(_ instrument: Instrument, own: String) {
        self.instrument = instrument
        priceCurrency = instrument.shownCurrency(own: own)
        currency = priceCurrency
    }

    public var isNew: Bool { original == nil }
    public var shape: Shape { Self.shape(of: kind) }

    public static func shape(of kind: Transaction.Kind) -> Shape {
        switch kind {
        case .buy, .sell: .trade
        case .reward, .transferIn, .transferOut: .units
        case .split: .split
        case .dividend, .interest, .deposit, .withdrawal, .fee, .tax: .money
        }
    }

    public var needsInstrument: Bool { Self.needsInstrument(kind) }

    private static func needsInstrument(_ kind: Transaction.Kind) -> Bool { shape(of: kind) != .money || kind == .dividend }

    /// True when the price is in one currency and the money moved in another.
    public var isPaidInAnotherCurrency: Bool { shape == .trade && priceCurrency != currency }

    /// What the trade costs or brings in all, fee and tax included.
    public var total: Decimal? {
        let gross = isPaidInAnotherCurrency || shape == .money ? amount : quantity.flatMap { quantity in price.map { $0 * quantity } }
        guard let gross else { return nil }
        let costs = (fee ?? 0) + (tax ?? 0)
        switch kind {
        case .buy, .withdrawal, .fee, .tax: return gross + costs
        default: return gross - costs
        }
    }

    /// What is still missing, or nil when it can be saved.
    public var problem: String? {
        if needsInstrument, instrument == nil { return "Choose an investment." }
        if accountID == nil { return "Choose an account." }
        if date > Date().addingTimeInterval(86_400) { return "The date is in the future." }
        switch shape {
        case .trade:
            if (quantity ?? 0) <= 0 { return "Enter how many you \(kind == .buy ? "bought" : "sold")." }
            if price == nil || price! < 0 { return "Enter the price per unit." }
            if isPaidInAnotherCurrency, (amount ?? 0) <= 0 { return "Enter the total in \(currency)." }
        case .units: if (quantity ?? 0) <= 0 { return "Enter the quantity." }
        case .money: if (amount ?? 0) <= 0 { return "Enter the amount." }
        case .split: if (splitRatio ?? 0) <= 0, original?.quantity ?? 0 == 0 { return "Enter how many new shares replace one old share." }
        }
        if (fee ?? 0) < 0 || (tax ?? 0) < 0 { return "Fee and tax cannot be negative." }
        return nil
    }

    /// The finished transaction. Nil while something is missing.
    public func transaction() -> Transaction? {
        guard problem == nil, let accountID else { return nil }
        var result = original ?? Transaction(accountID: accountID, kind: kind, date: date, currency: currency)
        // An imported total can differ from price times quantity by a rounding cent, so it stays unless something changed.
        let isSameTrade = original.map { $0.kind == kind && $0.quantity == quantity && $0.price == price && $0.currency == currency } ?? false
        result.accountID = accountID
        result.instrumentID = shape == .money && kind != .dividend && original?.instrumentID == nil ? nil : instrument?.id
        result.kind = kind
        result.date = date
        result.currency = currency
        result.fee = fee ?? 0
        result.tax = tax ?? 0
        result.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        switch shape {
        case .trade:
            result.quantity = quantity ?? 0
            result.price = price
            result.priceCurrency = priceCurrency
            if isPaidInAnotherCurrency { result.amount = amount } else if !isSameTrade { result.amount = nil }
            result.splitRatio = nil
        case .units:
            result.quantity = quantity ?? 0
            result.price = price
            result.priceCurrency = price == nil ? nil : priceCurrency
            if !isSameTrade { result.amount = nil }
            result.splitRatio = nil
            // Without its own currency the price counts in the currency it was typed in.
            if price != nil, !isSameTrade { result.currency = priceCurrency }
        case .money:
            result.quantity = kind == .fee || kind == .tax ? original?.quantity ?? 0 : 0
            result.price = nil
            result.priceCurrency = nil
            result.amount = amount
            result.splitRatio = nil
        case .split:
            result.price = nil
            result.priceCurrency = nil
            result.amount = nil
            result.splitRatio = splitRatio
            if splitRatio != nil { result.quantity = 0 }
        }
        return result
    }
}
