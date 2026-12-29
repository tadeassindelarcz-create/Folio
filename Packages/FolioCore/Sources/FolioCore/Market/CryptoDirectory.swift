import Foundation

/// The coins that Folio knows by name, with the codes the price feeds use.
///
/// Yahoo adds a number to coins that share a ticker with another one, for example "UNI7083-USD" for
/// Uniswap, so those are listed here.
public enum CryptoDirectory {
    public struct Coin: Hashable, Sendable {
        public var symbol: String
        public var name: String
        /// Yahoo's code without "-USD", when it is not simply the symbol.
        var yahoo: String?

        public var quoteSymbol: String { (yahoo ?? symbol) + "-USD" }
    }

    public static let coins: [Coin] = [
        ("BTC", "Bitcoin", nil), ("ETH", "Ethereum", nil), ("SOL", "Solana", nil), ("XRP", "XRP", nil), ("BNB", "BNB", nil),
        ("ADA", "Cardano", nil), ("DOGE", "Dogecoin", nil), ("TRX", "TRON", nil), ("AVAX", "Avalanche", nil), ("DOT", "Polkadot", nil),
        ("LINK", "Chainlink", nil), ("LTC", "Litecoin", nil), ("BCH", "Bitcoin Cash", nil), ("XLM", "Stellar", nil),
        ("XMR", "Monero", nil), ("ETC", "Ethereum Classic", nil), ("ATOM", "Cosmos", nil), ("UNI", "Uniswap", "UNI7083"),
        ("POL", "Polygon", "POL28321"), ("MATIC", "Polygon", nil), ("NEAR", "NEAR Protocol", nil), ("ALGO", "Algorand", nil),
        ("FIL", "Filecoin", nil), ("ICP", "Internet Computer", nil), ("VET", "VeChain", nil), ("HBAR", "Hedera", nil),
        ("AAVE", "Aave", nil), ("XTZ", "Tezos", nil), ("EOS", "EOS", nil), ("SAND", "The Sandbox", nil), ("MANA", "Decentraland", nil),
        ("AXS", "Axie Infinity", nil), ("CRV", "Curve DAO", nil), ("SNX", "Synthetix", nil), ("ZEC", "Zcash", nil), ("DASH", "Dash", nil),
        ("CRO", "Cronos", nil), ("SHIB", "Shiba Inu", nil), ("GRT", "The Graph", "GRT6719"), ("COMP", "Compound", "COMP5692"),
        ("SUI", "Sui", "SUI20947"), ("APT", "Aptos", "APT21794"), ("ARB", "Arbitrum", "ARB11841"), ("OP", "Optimism", nil),
        ("TON", "Toncoin", "TON11419"), ("PEPE", "Pepe", "PEPE24478"), ("IMX", "Immutable", "IMX10603"), ("STX", "Stacks", "STX4847"),
        ("TAO", "Bittensor", "TAO22974"), ("RENDER", "Render", nil), ("INJ", "Injective", nil), ("KAS", "Kaspa", nil), ("LDO", "Lido DAO", nil),
        ("MKR", "Maker", nil), ("BAT", "Basic Attention Token", nil), ("ENJ", "Enjin Coin", nil), ("ZRX", "0x", nil),
        ("1INCH", "1inch", nil), ("FET", "Artificial Superintelligence Alliance", nil), ("GALA", "Gala", nil), ("CHZ", "Chiliz", nil),
        ("THETA", "Theta Network", nil), ("FLOW", "Flow", nil), ("KSM", "Kusama", nil), ("NEO", "Neo", nil), ("QNT", "Quant", nil),
        ("EGLD", "MultiversX", nil), ("USDT", "Tether", nil), ("USDC", "USD Coin", nil), ("DAI", "Dai", nil), ("EURC", "Euro Coin", "EURC20641"),
        ("FDUSD", "First Digital USD", nil), ("BUSD", "Binance USD", nil), ("TUSD", "TrueUSD", nil), ("PYUSD", "PayPal USD", nil),
    ].map { Coin(symbol: $0.0, name: $0.1, yahoo: $0.2) }

    private static let bySymbol = Dictionary(uniqueKeysWithValues: coins.map { ($0.symbol, $0) })

    public static func coin(_ symbol: String) -> Coin? { bySymbol[symbol.uppercased()] }
    public static func isKnown(_ symbol: String) -> Bool { bySymbol[symbol.uppercased()] != nil }

    /// Works for coins that are not in the list too, as most use their plain symbol.
    public static func quoteSymbol(for symbol: String) -> String {
        coin(symbol)?.quoteSymbol ?? symbol.uppercased() + "-USD"
    }

    public static func search(_ text: String) -> [Coin] {
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return [] }
        return coins.filter { $0.symbol.lowercased().hasPrefix(query) || $0.name.lowercased().hasPrefix(query) }
            .sorted { ($0.symbol.lowercased() == query ? 0 : 1) < ($1.symbol.lowercased() == query ? 0 : 1) }
    }
}
