import Foundation

public enum AssetClass: String, Codable, CaseIterable, Sendable {
    case stock, etf, fund, crypto

    public var title: String {
        switch self {
        case .stock: "Stock"
        case .etf: "ETF"
        case .fund: "Fund"
        case .crypto: "Crypto"
        }
    }

    public var pluralTitle: String {
        switch self {
        case .stock: "Stocks"
        case .etf: "ETFs"
        case .fund: "Funds"
        case .crypto: "Crypto"
        }
    }
}

/// Something that can be held: a share, an ETF, a fund or a coin.
public struct Instrument: Codable, Identifiable, Hashable, Sendable {
    public struct ManualPrice: Codable, Hashable, Sendable {
        public var date: Date
        @Exact public var price: Decimal

        public init(date: Date, price: Decimal) {
            self.date = date
            self._price = Exact(wrappedValue: price)
        }
    }

    public var id: UUID
    public var assetClass: AssetClass
    /// Short code shown in the app, such as "AAPL" or "BTC".
    public var symbol: String
    public var name: String
    public var isin: String?
    /// The currency the price is quoted in.
    public var currency: String
    /// What the price feed calls it, such as "VWCE.DE" or "BTC-USD". Nil until it is matched.
    public var quoteSymbol: String?
    public var exchange: String?
    /// True for funds and pensions that no price feed covers. The user enters what they are worth.
    public var isPricedByHand: Bool
    public var manualPrices: [ManualPrice]

    public init(
        id: UUID = UUID(), assetClass: AssetClass, symbol: String, name: String, isin: String? = nil,
        currency: String, quoteSymbol: String? = nil, exchange: String? = nil, isPricedByHand: Bool = false, manualPrices: [ManualPrice] = []
    ) {
        self.id = id
        self.assetClass = assetClass
        self.symbol = symbol
        self.name = name
        self.isin = isin
        self.currency = currency
        self.quoteSymbol = quoteSymbol
        self.exchange = exchange
        self.isPricedByHand = isPricedByHand
        self.manualPrices = manualPrices
    }

    public var latestManualPrice: ManualPrice? { manualPrices.max { $0.date < $1.date } }

    /// False while a ticker or an ISIN stands in for the name.
    var hasProperName: Bool { !name.isEmpty && name != symbol && name != isin }

    /// The currency that prices are shown in. Coins trade in every currency, so theirs is the user's own.
    public func shownCurrency(own: String) -> String { assetClass == .crypto ? own : currency }
}
