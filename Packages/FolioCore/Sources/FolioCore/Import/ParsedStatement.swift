import Foundation

public enum StatementSource: String, Codable, CaseIterable, Sendable {
    case revolutStocks, revolutCrypto, revolutAccount, revolutSavings
    case trading212, xtb, interactiveBrokers, degiro, degiroAccount
    case binance, coinbase, kraken
    case custom

    public var title: String {
        switch self {
        case .revolutStocks: "Revolut stocks"
        case .revolutCrypto: "Revolut crypto"
        case .revolutAccount: "Revolut account"
        case .revolutSavings: "Revolut flexible funds"
        case .trading212: "Trading 212"
        case .xtb: "XTB"
        case .interactiveBrokers: "Interactive Brokers"
        case .degiro: "Degiro transactions"
        case .degiroAccount: "Degiro account"
        case .binance: "Binance"
        case .coinbase: "Coinbase"
        case .kraken: "Kraken"
        case .custom: "Matched by hand"
        }
    }

    public var institution: String {
        switch self {
        case .revolutStocks, .revolutCrypto, .revolutAccount, .revolutSavings: "Revolut"
        case .trading212: "Trading 212"
        case .xtb: "XTB"
        case .interactiveBrokers: "Interactive Brokers"
        case .degiro, .degiroAccount: "Degiro"
        case .binance: "Binance"
        case .coinbase: "Coinbase"
        case .kraken: "Kraken"
        case .custom: ""
        }
    }

    public var accountName: String {
        switch self {
        case .revolutStocks: "Revolut Stocks"
        case .revolutCrypto: "Revolut Crypto"
        case .revolutAccount: "Revolut"
        case .revolutSavings: "Revolut Flexible Funds"
        case .custom: "Imported account"
        default: institution
        }
    }

    public var accountKind: Account.Kind {
        switch self {
        case .revolutAccount: .bank
        case .revolutCrypto, .binance, .coinbase, .kraken: .crypto
        default: .brokerage
        }
    }
}

/// What a statement says, independent of the app it came from and of what is already saved.
public struct ParsedStatement: Sendable {
    /// How the statement names something that was traded.
    public struct InstrumentRef: Hashable, Sendable {
        public var assetClass: AssetClass?
        public var symbol: String
        public var name: String
        public var isin: String?
        public var currency: String?
        /// Price feed suffix when the statement gives away the exchange, such as ".DE".
        public var exchangeSuffix: String?

        public init(
            assetClass: AssetClass? = nil, symbol: String, name: String = "", isin: String? = nil,
            currency: String? = nil, exchangeSuffix: String? = nil
        ) {
            self.assetClass = assetClass
            self.symbol = symbol
            self.name = name
            self.isin = isin
            self.currency = currency
            self.exchangeSuffix = exchangeSuffix
        }
    }

    public struct Entry: Sendable {
        public var kind: Transaction.Kind
        public var date: Date
        public var hasTime = true
        public var instrument: InstrumentRef?
        public var quantity: Decimal = 0
        public var price: Decimal?
        public var priceCurrency: String?
        public var amount: Decimal?
        public var fee: Decimal = 0
        public var tax: Decimal = 0
        /// Nil means the statement's own currency.
        public var currency: String?
        public var note = ""
        public var externalID: String?
        public var row = 0
    }

    public struct Balance: Sendable {
        public var date: Date
        public var amount: Decimal
        public var currency: String?
        public var pocket = ""
    }

    /// A row that was left out, and why.
    public struct Skipped: Hashable, Sendable {
        public var row: Int
        public var text: String
        public var reason: String
    }

    public struct ClosingPosition: Sendable {
        public var instrument: InstrumentRef
        public var quantity: Decimal
        /// What was paid per unit on average, when the statement says so.
        public var averageCost: Decimal?
    }

    public var source: StatementSource
    public var accountName: String
    public var accountKind: Account.Kind
    public var cashPolicy: Account.CashPolicy
    /// The account's currency, or nil when the file does not say.
    public var currency: String?
    public var entries: [Entry] = []
    public var balances: [Balance] = []
    /// Holdings the statement lists at its end date, used to spot missing history.
    public var closingPositions: [ClosingPosition] = []
    public var periodStart: Date?
    public var periodEnd: Date?
    public var skipped: [Skipped] = []

    public init(source: StatementSource, cashPolicy: Account.CashPolicy = .enteredBalances, currency: String? = nil) {
        self.source = source
        self.accountName = source.accountName
        self.accountKind = source.accountKind
        self.cashPolicy = cashPolicy
        self.currency = currency
    }

    /// True when some amounts have no currency and the user has to say which one it is.
    public var needsCurrency: Bool {
        currency == nil && (entries.contains { $0.currency == nil } || balances.contains { $0.currency == nil })
    }

    mutating func skip(_ row: Int, _ text: String, _ reason: String) {
        skipped.append(Skipped(row: row, text: text, reason: reason))
    }

    /// Fills in names and codes found elsewhere in the statement.
    mutating func describeInstruments(_ describe: (InstrumentRef) -> InstrumentRef) {
        for index in entries.indices { entries[index].instrument = entries[index].instrument.map(describe) }
    }

    /// Keeps the last balance of each day, which is the one that counts.
    mutating func compactBalances() {
        struct Account: Hashable { var currency: String?; var pocket: String }
        var kept: [Balance] = []
        for (_, group) in Dictionary(grouping: balances, by: { Account(currency: $0.currency, pocket: $0.pocket) }) {
            // Some statements list the newest day first. Rows that share a time then run backwards too.
            let sample = group.first!.date == group.last!.date ? balances : group
            let newestFirst = sample.first!.date > sample.last!.date
            var last: [Day: Balance] = [:]
            for balance in newestFirst ? group.reversed() : group {
                let day = Day(balance.date)
                if let known = last[day], known.date > balance.date { continue }
                last[day] = balance
            }
            kept += last.values
        }
        balances = kept.sorted { ($0.date, $0.pocket) < ($1.date, $1.pocket) }
    }
}

/// Recognises and reads one kind of statement.
protocol StatementParser: Sendable {
    /// Returns nil when the file is something else.
    func parse(_ document: StatementDocument) throws -> ParsedStatement?
}

public enum StatementImporter {
    static let parsers: [any StatementParser] = [
        RevolutStocksParser(), RevolutCryptoParser(), RevolutSavingsParser(), RevolutAccountParser(),
        Trading212Parser(), XTBParser(), InteractiveBrokersParser(), DegiroTransactionsParser(), DegiroAccountParser(),
        BinanceParser(), CoinbaseParser(), KrakenParser(),
    ]

    /// Reads a statement from a known app. Throws `notRecognized` when none matches.
    public static func parse(_ document: StatementDocument) throws -> ParsedStatement {
        for parser in parsers {
            guard var statement = try parser.parse(document) else { continue }
            guard !statement.entries.isEmpty || !statement.balances.isEmpty || !statement.closingPositions.isEmpty
                || !statement.skipped.isEmpty
            else { throw ImportError.nothingFound(statement.source.institution) }
            statement.entries.sort { $0.date < $1.date }
            statement.compactBalances()
            return statement
        }
        throw ImportError.notRecognized
    }
}

/// Small helpers shared by the parsers.
enum Parsing {
    static func looksLikeISIN(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count == 12 else { return false }
        return scalars[0...1].allSatisfy { ("A"..."Z").contains($0) }
            && scalars[2...10].allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
            && ("0"..."9").contains(scalars[11])
    }

    /// Fund names nearly always say so.
    static func assetClass(fromName name: String) -> AssetClass? {
        let words = Set(HeaderText.fold(name).split(separator: " ").map(String.init))
        return words.isDisjoint(with: ["etf", "ucits", "etc", "etn", "etp"]) ? nil : .etf
    }

    static func isin(in text: String) -> String? {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).first(where: looksLikeISIN)
    }
}

extension String {
    /// Brokers often shout: "ISHARES CORE S&P 500 UCITS ETF" becomes "iShares Core S&P 500 UCITS ETF".
    var capitalizedIfShouting: String {
        guard self == uppercased(), contains(where: \.isLetter) else { return self }
        return components(separatedBy: " ").map { word in
            if word == "ISHARES" { return "iShares" }
            let isCode = word.dropLast().contains { $0.isNumber || $0 == "&" || $0 == "." } || word.last?.isNumber ?? false
                || word.count == 1 || Self.keptUppercase.contains(word)
            return isCode ? word : word.capitalized
        }.joined(separator: " ")
    }

    private static let keptUppercase: Set<String> = [
        "ETF", "ETC", "ETN", "ETP", "UCITS", "USD", "EUR", "GBP", "CHF", "MSCI", "FTSE", "SPDR", "DAX", "MDAX", "CAC", "REIT", "ADR", "ESG",
        "SRI", "EM", "EMU", "US", "USA", "UK", "EU", "II", "III", "IV", "SA", "AG", "NV", "SE", "PLC", "AB", "ASA", "KGAA", "GDR", "IMI",
        "WS", "HSBC", "UBS", "BNP", "ING", "SAP", "IBM", "ASML", "AMD", "CEZ", "PKO", "PZU", "KGHM", "BMW", "LVMH", "DWS",
    ]
}
