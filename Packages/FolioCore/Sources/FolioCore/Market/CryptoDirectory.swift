import Foundation

/// The coins that Folio knows by name, with the codes the price services use.
public enum CryptoDirectory {
    public struct Coin: Hashable, Sendable {
        public var symbol: String
        public var name: String
        public var quoteSymbol: String { (CryptoDirectory.yahoo[symbol] ?? symbol) + "-USD" }
    }

    public static let coins: [Coin] = names.map { Coin(symbol: $0.key, name: $0.value) }

    /// The best known first, as that is the order of suggestions.
    private static let names: KeyValuePairs = [
        "BTC": "Bitcoin", "ETH": "Ethereum", "SOL": "Solana", "XRP": "XRP", "BNB": "BNB", "ADA": "Cardano", "DOGE": "Dogecoin",
        "TRX": "TRON", "AVAX": "Avalanche", "DOT": "Polkadot", "LINK": "Chainlink", "LTC": "Litecoin", "BCH": "Bitcoin Cash",
        "XLM": "Stellar", "XMR": "Monero", "HYPE": "Hyperliquid", "SUI": "Sui", "TON": "Toncoin", "SHIB": "Shiba Inu", "HBAR": "Hedera",
        "UNI": "Uniswap", "AAVE": "Aave", "NEAR": "NEAR Protocol", "POL": "Polygon", "MATIC": "Polygon (MATIC)",
        "ETC": "Ethereum Classic", "ICP": "Internet Computer", "APT": "Aptos", "ATOM": "Cosmos", "ALGO": "Algorand", "VET": "VeChain",
        "FIL": "Filecoin", "ARB": "Arbitrum", "OP": "Optimism", "TAO": "Bittensor", "ZEC": "Zcash", "PEPE": "Pepe",
        "TRUMP": "Official Trump", "WLFI": "World Liberty Financial", "ONDO": "Ondo", "ENA": "Ethena", "WLD": "Worldcoin",
        "KAS": "Kaspa", "RENDER": "Render", "INJ": "Injective", "IMX": "Immutable", "STX": "Stacks", "GRT": "The Graph",
        "LDO": "Lido DAO", "CRO": "Cronos", "MNT": "Mantle", "OKB": "OKB", "LEO": "UNUS SED LEO", "GT": "GateToken",
        "KCS": "KuCoin Token", "NEXO": "Nexo", "QNT": "Quant", "XAUT": "Tether Gold", "PAXG": "PAX Gold", "TIA": "Celestia",
        "SEI": "Sei", "JUP": "Jupiter", "BONK": "Bonk", "WIF": "dogwifhat", "PENGU": "Pudgy Penguins", "PUMP": "Pump.fun",
        "SPX": "SPX6900", "FARTCOIN": "Fartcoin", "VIRTUAL": "Virtuals Protocol", "JTO": "Jito", "PYTH": "Pyth Network",
        "RAY": "Raydium", "ENS": "Ethereum Name Service", "ZRO": "LayerZero", "S": "Sonic", "FTM": "Fantom", "STRK": "Starknet",
        "ZK": "ZKsync", "W": "Wormhole", "EIGEN": "EigenCloud", "ETHFI": "ether.fi", "PENDLE": "Pendle", "MORPHO": "Morpho",
        "AERO": "Aero", "SKY": "Sky", "ASTER": "Aster", "CC": "Canton", "DEEP": "DeepBook", "KAITO": "KAITO", "BERA": "Berachain",
        "PI": "Pi", "XDC": "XDC Network", "FLR": "Flare", "XTZ": "Tezos", "EOS": "EOS", "SAND": "The Sandbox", "MANA": "Decentraland",
        "AXS": "Axie Infinity", "CRV": "Curve DAO", "SNX": "Synthetix", "DASH": "Dash", "COMP": "Compound", "MKR": "Maker",
        "BAT": "Basic Attention Token", "ENJ": "Enjin Coin", "ZRX": "0x", "1INCH": "1inch",
        "FET": "Artificial Superintelligence Alliance", "GALA": "Gala", "CHZ": "Chiliz", "THETA": "Theta Network", "FLOW": "Flow",
        "KSM": "Kusama", "NEO": "Neo", "EGLD": "MultiversX", "DYDX": "dYdX", "GMX": "GMX", "CAKE": "PancakeSwap", "SUSHI": "SushiSwap",
        "RUNE": "THORChain", "YFI": "yearn.finance", "UMA": "UMA", "BAL": "Balancer", "KNC": "Kyber Network", "BNT": "Bancor",
        "LRC": "Loopring", "ANKR": "Ankr", "API3": "API3", "MASK": "Mask Network", "AUDIO": "Audius", "APE": "ApeCoin", "BLUR": "Blur",
        "GMT": "STEPN", "MAGIC": "Treasure", "IOTA": "IOTA", "XEC": "eCash", "ZIL": "Zilliqa", "QTUM": "Qtum", "ONT": "Ontology",
        "ICX": "ICON", "WAVES": "Waves", "RVN": "Ravencoin", "SC": "Siacoin", "DGB": "DigiByte", "ZEN": "Horizen", "DCR": "Decred",
        "BSV": "Bitcoin SV", "KDA": "Kadena", "ROSE": "Oasis", "KAVA": "Kava", "CELO": "Celo", "MINA": "Mina", "CFX": "Conflux",
        "JASMY": "JasmyCoin", "HNT": "Helium", "AR": "Arweave", "AKT": "Akash Network", "LPT": "Livepeer", "GLM": "Golem",
        "STORJ": "Storj", "SKL": "SKALE", "GNO": "Gnosis", "RPL": "Rocket Pool", "SSV": "ssv.network", "CVX": "Convex Finance",
        "RSR": "Reserve Rights", "NMR": "Numeraire", "OCEAN": "Ocean Protocol", "BAND": "Band", "LQTY": "Liquity", "ACH": "Alchemy Pay",
        "BTT": "BitTorrent", "JST": "JUST", "VVV": "Venice Token", "XCN": "Onyxcoin", "NOT": "Notcoin", "LUNA": "Terra",
        "LUNC": "Terra Classic", "ONE": "Harmony", "XNO": "Nano", "XEM": "NEM", "ORDI": "ORDI", "WBTC": "Wrapped Bitcoin",
        "STETH": "Lido Staked ETH", "WBETH": "Wrapped Beacon ETH", "CBETH": "Coinbase Wrapped Staked ETH", "BNSOL": "Binance Staked SOL",
        "USDT": "Tether", "USDC": "USD Coin", "DAI": "Dai", "USDE": "Ethena USDe", "USDS": "USDS", "USD1": "World Liberty Financial USD",
        "PYUSD": "PayPal USD", "FDUSD": "First Digital USD", "RLUSD": "Ripple USD", "TUSD": "TrueUSD", "USDP": "Pax Dollar",
        "GUSD": "Gemini Dollar", "BUSD": "Binance USD", "EURC": "Euro Coin",
    ]

    /// Yahoo adds a number to coins that share a ticker with another one. Coins that were renamed have the code of their successor.
    private static let yahoo: [String: String] = [
        "AERO": "AERO29270", "APE": "APE18876", "APT": "APT21794", "ARB": "ARB11841", "ASTER": "ASTER36341", "CC": "CC37263",
        "COMP": "COMP5692", "DEEP": "DEEP33391", "FTM": "S32684", "GMT": "GMT18069", "GMX": "GMX11857", "GRT": "GRT6719",
        "HYPE": "HYPE32196", "IMX": "IMX10603", "JUP": "JUP29210", "LUNA": "LUNA20314", "MAGIC": "MAGIC14783", "MASK": "MASK8536",
        "MATIC": "POL28321", "MNT": "MNT27075", "MORPHO": "MORPHO34104", "ONE": "ONE3945", "PENGU": "PENGU34466", "PEPE": "PEPE24478",
        "PI": "PI35697", "POL": "POL28321", "PUMP": "PUMP36507", "S": "S32684", "SKY": "SKY33038", "SPX": "SPX28081",
        "STRK": "STRK22691", "STX": "STX4847", "SUI": "SUI20947", "TAO": "TAO22974", "TON": "TON11419", "TRUMP": "TRUMP35336",
        "UNI": "UNI7083", "USD1": "USD136148", "USDE": "USDE29470", "USDS": "USDS33039", "VVV": "VVV35509", "WLFI": "WLFI33251",
        "XCN": "XCN18679", "ZK": "ZK24091", "ZRO": "ZRO26997",
    ]

    private static let bySymbol = Dictionary(uniqueKeysWithValues: coins.map { ($0.symbol, $0) })
    private static let byQuoteSymbol = Dictionary(coins.map { ($0.quoteSymbol, $0) }, uniquingKeysWith: { first, _ in first })

    public static func coin(_ symbol: String) -> Coin? { bySymbol[symbol.uppercased()] }
    public static func isKnown(_ symbol: String) -> Bool { bySymbol[symbol.uppercased()] != nil }
    static func coin(quotedAs quoteSymbol: String) -> Coin? { byQuoteSymbol[quoteSymbol] }

    /// Works for coins that are not in the list too, as most use their plain symbol.
    public static func quoteSymbol(for symbol: String) -> String {
        coin(symbol)?.quoteSymbol ?? symbol.uppercased() + "-USD"
    }

    /// The ticker people know, without the number that Yahoo may have added.
    public static func symbol(for quoteSymbol: String) -> String {
        if let coin = coin(quotedAs: quoteSymbol) { return coin.symbol }
        let code = quoteSymbol.replacingOccurrences(of: "-USD", with: "")
        return code.wholeMatch(of: /(.+?)\d{4,5}/).map { String($0.1) } ?? code
    }

    public static func search(_ text: String) -> [Coin] {
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return [] }
        return coins.filter { $0.symbol.lowercased().hasPrefix(query) || $0.name.lowercased().hasPrefix(query) }
            .sorted { ($0.symbol.lowercased() == query ? 0 : 1) < ($1.symbol.lowercased() == query ? 0 : 1) }
    }
}
