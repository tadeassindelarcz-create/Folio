import Foundation

/// Building blocks shared by the exchange parsers.
enum CoinTrade {
    /// Turns one exchange of coins into entries.
    ///
    /// Paying with fiat or a stablecoin is a plain purchase. Paying with another coin is a purchase of
    /// one and a sale of the other, both valued in the coin that was paid.
    static func entries(
        date: StatementDate.Value, row: Int, received: (coin: String, amount: Decimal), paid: (coin: String, amount: Decimal),
        fee: (coin: String, amount: Decimal)?, reference: String?
    ) -> [ParsedStatement.Entry] {
        var result: [ParsedStatement.Entry] = []
        var received = received
        var paid = paid
        var otherFee: (coin: String, amount: Decimal)?
        var moneyFee: Decimal = 0

        if let fee, fee.amount > 0 {
            if Currency.isCashLike(fee.coin), fee.coin == received.coin || fee.coin == paid.coin {
                moneyFee = fee.amount
            } else if fee.coin == received.coin {
                received.amount -= fee.amount
            } else if fee.coin == paid.coin {
                paid.amount += fee.amount
            } else {
                otherFee = fee
            }
        }

        func entry(_ kind: Transaction.Kind, _ coin: String, _ units: Decimal, value: Decimal, in currency: String) {
            var entry = ParsedStatement.Entry(kind: kind, date: date.date, hasTime: date.hasTime)
            entry.row = row
            entry.instrument = .init(assetClass: .crypto, symbol: coin)
            entry.quantity = units
            entry.amount = value
            entry.price = units == 0 ? nil : (value / units).rounded(12)
            entry.priceCurrency = currency
            entry.currency = currency
            entry.fee = moneyFee
            entry.externalID = reference.map { "\($0)-\(coin)" }
            result.append(entry)
        }

        switch (Currency.isCashLike(received.coin), Currency.isCashLike(paid.coin)) {
        case (false, true): entry(.buy, received.coin, received.amount, value: paid.amount, in: paid.coin)
        case (true, false): entry(.sell, paid.coin, paid.amount, value: received.amount, in: received.coin)
        case (false, false):
            entry(.sell, paid.coin, paid.amount, value: paid.amount, in: paid.coin)
            entry(.buy, received.coin, received.amount, value: paid.amount, in: paid.coin)
        case (true, true):
            result += cash(date: date, row: row, from: paid, to: received, note: "Currency conversion")
        }
        if let otherFee { result.append(feeInCoins(otherFee, date: date, row: row)) }
        return result
    }

    static func cash(
        date: StatementDate.Value, row: Int, from: (coin: String, amount: Decimal), to: (coin: String, amount: Decimal), note: String
    ) -> [ParsedStatement.Entry] {
        [(Transaction.Kind.withdrawal, from), (.deposit, to)].map { kind, side in
            var entry = ParsedStatement.Entry(kind: kind, date: date.date, hasTime: date.hasTime)
            entry.row = row
            entry.amount = side.amount
            entry.currency = side.coin
            entry.note = note
            return entry
        }
    }

    /// A fee paid with coins the account holds, such as BNB on Binance.
    static func feeInCoins(_ fee: (coin: String, amount: Decimal), date: StatementDate.Value, row: Int) -> ParsedStatement.Entry {
        var entry = ParsedStatement.Entry(kind: .fee, date: date.date, hasTime: date.hasTime)
        entry.row = row
        if Currency.isCashLike(fee.coin) {
            entry.amount = fee.amount
        } else {
            entry.instrument = .init(assetClass: .crypto, symbol: fee.coin)
            entry.quantity = fee.amount
        }
        entry.currency = fee.coin
        return entry
    }

    /// One coin or currency entering or leaving the account.
    static func movement(
        _ coin: String, _ change: Decimal, reward: Bool, date: StatementDate.Value, row: Int, note: String = ""
    ) -> ParsedStatement.Entry {
        var entry = ParsedStatement.Entry(kind: .deposit, date: date.date, hasTime: date.hasTime)
        entry.row = row
        entry.currency = coin
        entry.note = note
        if Currency.isCashLike(coin) {
            entry.kind = reward ? .interest : change > 0 ? .deposit : .withdrawal
            entry.amount = reward ? change : change.magnitudeValue
        } else {
            entry.kind = reward && change > 0 ? .reward : change > 0 ? .transferIn : .transferOut
            entry.instrument = .init(assetClass: .crypto, symbol: coin)
            entry.quantity = change.magnitudeValue
            entry.currency = "USD"
        }
        return entry
    }

    /// Splits "BTCUSDT" where the pair has no separator.
    static func split(pair: String, quotes: [String]) -> (base: String, quote: String)? {
        for separator in ["/", "-", "_"] {
            let parts = pair.components(separatedBy: separator)
            if parts.count == 2 { return (parts[0], parts[1]) }
        }
        guard let quote = quotes.first(where: { pair.hasSuffix($0) && pair.count > $0.count }) else { return nil }
        return (String(pair.dropLast(quote.count)), quote)
    }
}

/// Binance: spot trades, converted coins and the full transaction history.
struct BinanceParser: StatementParser {
    private static let quotes = [
        "FDUSD", "USDT", "USDC", "BUSD", "TUSD", "USDP", "DAI", "EUR", "GBP", "TRY", "BRL", "AUD", "PLN", "RON", "CZK", "UAH",
        "ZAR", "JPY", "ARS", "MXN", "USD", "BTC", "ETH", "BNB", "XRP", "TRX", "DOGE", "SOL",
    ]

    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        for sheet in document.sheets {
            if let table = Table.find(in: sheet, required: [["utc time", "time"], ["account"], ["operation"], ["coin"], ["change"]]) {
                return readHistory(table)
            }
            if let table = Table.find(in: sheet, required: [["date utc"], ["pair"], ["side"], ["price"], ["executed"], ["amount"], ["fee"]]) {
                return readTrades(table)
            }
            if let table = Table.find(in: sheet, required: [["date utc"], ["market"], ["type"], ["amount"], ["total"], ["fee coin"]]) {
                return readOldTrades(table)
            }
            if let table = Table.find(in: sheet, required: [["pair"], ["type"], ["sell"], ["buy"], ["inverse price"], ["status"]]) {
                return readConversions(table)
            }
        }
        return nil
    }

    private func readTrades(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .binance)
        for row in table.rows {
            let pair = row[table.column("pair")]
            // "290.5USDT": the coin is what the pair ends with.
            let amountText = row[table.column("amount")]
            guard let when = StatementDate.parse(row[table.column("date utc")]),
                let (base, quote) = CoinTrade.split(pair: pair, quotes: Self.quotes.filter { amountText.hasSuffix($0) }),
                let units = number(row[table.column("executed")], coin: base), let total = number(amountText, coin: quote)
            else {
                statement.skip(row.number, pair, "Incomplete trade")
                continue
            }
            add(
                to: &statement, isBuy: row[table.column("side")].uppercased() == "BUY", base: base, quote: quote, units: units,
                total: total, fee: Self.coinAmount(row[table.column("fee")]), date: when, row: row.number)
        }
        return statement
    }

    private func readOldTrades(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .binance)
        for row in table.rows {
            let pair = row[table.column("market")]
            guard let when = StatementDate.parse(row[table.column("date utc")]),
                let (base, quote) = CoinTrade.split(pair: pair, quotes: Self.quotes),
                let units = LooseNumber.parse(row[table.column("amount")], mark: .point),
                let total = LooseNumber.parse(row[table.column("total")], mark: .point)
            else {
                statement.skip(row.number, pair, "Incomplete trade")
                continue
            }
            let fee = LooseNumber.parse(row[table.column("fee")], mark: .point).map { (coin: row[table.column("fee coin")], amount: $0) }
            add(
                to: &statement, isBuy: row[table.column("type")].uppercased() == "BUY", base: base, quote: quote, units: units,
                total: total, fee: fee, date: when, row: row.number)
        }
        return statement
    }

    private func add(
        to statement: inout ParsedStatement, isBuy: Bool, base: String, quote: String, units: Decimal, total: Decimal,
        fee: (coin: String, amount: Decimal)?, date: StatementDate.Value, row: Int
    ) {
        statement.entries += CoinTrade.entries(
            date: date, row: row, received: isBuy ? (base, units) : (quote, total), paid: isBuy ? (quote, total) : (base, units),
            fee: fee, reference: nil)
    }

    private func readConversions(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .binance)
        for row in table.rows where row[table.column("status")].lowercased().hasPrefix("success") {
            guard let when = StatementDate.parse(row[table.column("date", "date utc")]),
                let sold = Self.coinAmount(row[table.column("sell")]), let bought = Self.coinAmount(row[table.column("buy")])
            else {
                statement.skip(row.number, row[table.column("pair")], "Incomplete conversion")
                continue
            }
            statement.entries += CoinTrade.entries(date: when, row: row.number, received: bought, paid: sold, fee: nil, reference: nil)
        }
        return statement
    }

    /// What one row of the transaction history is about.
    private enum Operation {
        case trade, fee, reward, movement
        /// Coins that move between the user's own Binance wallets.
        case ownWallets
        case loan, unknown

        init(_ name: String) {
            func has(_ words: String...) -> Bool { words.contains(where: name.contains) }
            func starts(_ words: String...) -> Bool { words.contains(where: name.hasPrefix) }

            if has("loan", "borrow", "repayment") {
                self = .loan
            } else if name == "fee" || name == "transaction fee" || name == "bnb fee deduction" {
                self = .fee
            } else if ["buy", "sell", "eth 2.0 staking", "leverage token redemption", "liquid swap sell"].contains(name)
                || starts("transaction ", "large otc trading", "binance convert", "buy crypto", "token swap - rede", "auto-invest transaction")
                || has("assets exchange", "auto-conversion", "conversion transfer", "swap farming transaction") {
                self = .trade
            } else if starts("transfer_") || name == "transfer" || name == "launchpad subscribe"
                || has("transfer between", "collateral transfer", "subscription", "redemption", "purchase", "liquid swap add", "liquidity farming") {
                self = .ownWallets
            } else if ["token swap - distribution", "asset recovery", "leveraged coin consolidation", "send", "receive", "crypto box"].contains(name)
                || has("deposit", "withdraw", "fiat", "p2p", "card spending") {
                self = .movement
            } else if name == "asset - transfer"
                || has("interest", "reward", "airdrop", "distribution", "cashback", "commission", "referral", "voucher", "launchpool", "mining") {
                self = .reward
            } else {
                self = .unknown
            }
        }
    }

    /// Everything that was traded at one moment.
    private struct Exchange {
        var date: StatementDate.Value
        var row: Int
        var changes: [String: Decimal] = [:]
        var fees: [String: Decimal] = [:]

        /// The coins that came in, or those that went out.
        func side(_ sign: Decimal) -> [(coin: String, amount: Decimal)] {
            changes.filter { $0.value * sign > 0 }.map { (coin: $0.key, amount: $0.value * sign) }.sorted { $0.coin < $1.coin }
        }
        var isOneSided: Bool { side(1).isEmpty != side(-1).isEmpty }
    }

    /// The transaction history lists every change to every coin, so a trade is spread over several
    /// rows that share a time. They are added up and matched again here.
    private func readHistory(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .binance, cashPolicy: .followsTransactions)
        var exchanges: [Date: Exchange] = [:]

        for row in table.rows {
            let time = row[table.column("utc time", "time")]
            let operation = row[table.column("operation")].lowercased()
            let coin = row[table.column("coin")].uppercased()
            guard let when = StatementDate.parse(time), let change = LooseNumber.parse(row[table.column("change")], mark: .point),
                change != 0
            else { continue }
            let kind = Operation(operation)
            if kind == .ownWallets { continue }
            let account = row[table.column("account")].lowercased()
            if account.contains("futures") || account.contains("margin") {
                statement.skip(row.number, "\(coin) \(operation)", "Margin and futures are not supported")
                continue
            }

            switch kind {
            case .trade: exchanges[when.date, default: Exchange(date: when, row: row.number)].changes[coin, default: 0] += change
            case .fee: exchanges[when.date, default: Exchange(date: when, row: row.number)].fees[coin, default: 0] -= change
            case .reward, .movement:
                statement.entries.append(CoinTrade.movement(coin, change, reward: kind == .reward, date: when, row: row.number))
            case .loan: statement.skip(row.number, "\(coin) \(operation)", "Loans are not supported")
            case .unknown, .ownWallets: statement.skip(row.number, "\(coin) \(operation)", "Type not known")
            }
        }

        for var exchange in joined(exchanges.values.sorted { $0.date.date < $1.date.date }) {
            let gained = exchange.side(1)
            let given = exchange.side(-1)
            if gained.count == 1, given.count == 1 {
                // One fee can be a part of the trade. Others are paid with coins that have nothing to do with it.
                let traded = [gained[0].coin, given[0].coin]
                let own = traded.first { exchange.fees[$0] ?? 0 > 0 }
                let fee = own.flatMap { coin in exchange.fees.removeValue(forKey: coin).map { (coin: coin, amount: $0) } }
                statement.entries += CoinTrade.entries(
                    date: exchange.date, row: exchange.row, received: gained[0], paid: given[0], fee: fee, reference: nil)
            } else {
                // Several coins at once, such as sweeping small amounts into BNB.
                for (coin, change) in exchange.changes.sorted(by: { $0.key < $1.key }) where change != 0 {
                    statement.entries.append(CoinTrade.movement(coin, change, reward: false, date: exchange.date, row: exchange.row))
                }
            }
            for (coin, amount) in exchange.fees.sorted(by: { $0.key < $1.key }) where amount > 0 {
                statement.entries.append(CoinTrade.feeInCoins((coin, amount), date: exchange.date, row: exchange.row))
            }
        }
        return statement
    }

    /// The two sides of a trade can be written down one second apart.
    private func joined(_ exchanges: [Exchange]) -> [Exchange] {
        var result: [Exchange] = []
        for exchange in exchanges {
            if let last = result.last, last.isOneSided, exchange.isOneSided, last.side(1).isEmpty != exchange.side(1).isEmpty,
                exchange.date.date.timeIntervalSince(last.date.date) <= 1 {
                result[result.count - 1].changes.merge(exchange.changes) { $0 + $1 }
                result[result.count - 1].fees.merge(exchange.fees) { $0 + $1 }
            } else {
                result.append(exchange)
            }
        }
        return result
    }

    private func number(_ text: String, coin: String) -> Decimal? {
        guard text.hasSuffix(coin) else { return LooseNumber.parse(text, mark: .point) }
        return LooseNumber.parse(String(text.dropLast(coin.count)), mark: .point)
    }

    /// Reads "0.00001BTC" and "100 USDT".
    static func coinAmount(_ text: String) -> (coin: String, amount: Decimal)? {
        guard let money = LooseNumber.parseMoney(text, mark: .point), let coin = money.currency else { return nil }
        return (coin, money.value.magnitudeValue)
    }
}

/// Coinbase's transaction history.
struct CoinbaseParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        for sheet in document.sheets {
            guard let table = Table.find(in: sheet, required: [["timestamp"], ["transaction type"], ["asset"], ["quantity transacted"]])
            else { continue }
            return read(table)
        }
        return nil
    }

    private func read(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .coinbase)
        let currencyColumn = table.column("price currency", "spot price currency")
        let price = table.column("price at transaction", "spot price at transaction") ?? table.header.firstIndex { $0.hasSuffix("spot price at transaction") }
        let subtotalColumn = table.header.firstIndex { $0.hasSuffix("subtotal") }
        let feeColumn = table.header.firstIndex { $0.hasPrefix("fees") || $0.hasSuffix(" fees") }
        // The oldest layout puts the currency in the titles: "EUR Subtotal".
        let titleCurrency = subtotalColumn.map { table.header[$0].split(separator: " ")[0].uppercased() }.flatMap { Currency.isFiat($0) ? $0 : nil }

        for row in table.rows {
            let type = row[table.column("transaction type")].lowercased()
            let coin = Self.coin(row[table.column("asset")])
            guard let when = StatementDate.parse(row[table.column("timestamp")]),
                let signed = LooseNumber.parse(row[table.column("quantity transacted")], mark: .point), signed != 0, !coin.isEmpty
            else { continue }
            let units = signed.magnitudeValue
            let subtotal = LooseNumber.parse(row[subtotalColumn], mark: .point)?.magnitudeValue
            let fee = LooseNumber.parse(row[feeColumn], mark: .point)?.magnitudeValue ?? 0
            let currency = row[currencyColumn].isEmpty ? titleCurrency ?? "USD" : row[currencyColumn].uppercased()
            let notes = row[table.column("notes")]
            let reference = row[table.column("id")].isEmpty ? nil : row[table.column("id")]

            var entry = ParsedStatement.Entry(kind: .buy, date: when.date, hasTime: when.hasTime)
            entry.row = row.number
            entry.instrument = .init(assetClass: .crypto, symbol: coin)
            entry.quantity = units
            entry.price = LooseNumber.parse(row[price], mark: .point)
            entry.priceCurrency = currency
            entry.amount = subtotal
            entry.currency = currency
            entry.externalID = reference

            switch type {
            case _ where type.hasSuffix("trade buy") || type.hasSuffix("trade sell") || type == "buy" || type == "sell" || type == "credit":
                guard !Currency.isFiat(coin) else { continue }
                entry.kind = type.hasSuffix("sell") ? .sell : .buy
                entry.fee = fee
                statement.entries.append(entry)
                addStablecoinSide(notes: notes, isBuy: entry.kind == .buy, date: when, row: row.number, to: &statement)
            case "convert":
                // "Converted 0.1 ETH to 0.005 BTC"
                guard let match = notes.firstMatch(of: /Converted ([\d.,]+) (\w+) to ([\d.,]+) (\w+)/),
                    let bought = LooseNumber.parse(String(match.3), mark: .point)
                else {
                    statement.skip(row.number, notes, "Conversion not understood")
                    continue
                }
                let target = Self.coin(String(match.4))
                if target == coin { continue }  // Renamed coins, such as ETH2 to ETH.
                entry.kind = .sell
                entry.fee = fee
                statement.entries.append(entry)
                entry.kind = .buy
                entry.fee = 0
                entry.amount = subtotal.map { max($0 - fee, 0) }
                entry.quantity = bought
                entry.price = nil
                entry.instrument = .init(assetClass: .crypto, symbol: target)
                entry.externalID = reference.map { $0 + "-\(target)" }
                statement.entries.append(entry)
            case _ where type.contains("reward") || type.contains("staking income") || type.contains("coinbase earn")
                || type.contains("interest") || type.contains("rebate"):
                guard !Currency.isFiat(coin) else { continue }
                entry.kind = .reward
                statement.entries.append(entry)
            case _ where type.contains("staking transfer") || type.contains("unstaking") || type == "transfer"
                || type.contains("vault") || type.contains("savings"):
                continue  // Between the user's own Coinbase wallets.
            case _ where Currency.isFiat(coin):
                continue  // Money in and out of the wallet. The cash balance is entered by hand.
            case _ where type.contains("receive") || type.contains("deposit") || type.contains("migration") && signed > 0:
                entry.kind = .transferIn
                statement.entries.append(entry)
            case _ where type.contains("send") || type.contains("withdrawal") || type.contains("spend") || type.contains("migration"):
                entry.kind = .transferOut
                statement.entries.append(entry)
            default:
                statement.skip(row.number, "\(coin) \(type)", "Type not known")
            }
        }
        return statement
    }

    /// Trades paid with USDC lower the USDC that is held: "Bought 0.01 BTC for 300 USDC on BTC-USDC at 30000 USDC/BTC".
    private func addStablecoinSide(
        notes: String, isBuy: Bool, date: StatementDate.Value, row: Int, to statement: inout ParsedStatement
    ) {
        guard let match = notes.firstMatch(of: /(?:Bought|Sold) [\d.,]+ \w+ for ([\d.,]+) (\w+)/),
            let amount = LooseNumber.parse(String(match.1), mark: .point), let fiat = Currency.stablecoins[String(match.2)]
        else { return }
        var entry = ParsedStatement.Entry(kind: isBuy ? .sell : .buy, date: date.date, hasTime: date.hasTime)
        entry.row = row
        entry.instrument = .init(assetClass: .crypto, symbol: String(match.2))
        entry.quantity = amount
        entry.price = 1
        entry.priceCurrency = fiat
        entry.amount = amount
        entry.currency = fiat
        statement.entries.append(entry)
    }

    private static func coin(_ code: String) -> String { code.uppercased() == "ETH2" ? "ETH" : code.uppercased() }
}

/// Kraken: the ledger export, which lists every movement, and the trades export.
struct KrakenParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        for sheet in document.sheets {
            if let table = Table.find(in: sheet, required: [["txid"], ["refid"], ["time"], ["type"], ["asset"], ["amount"], ["fee"]]) {
                return readLedger(table)
            }
            if let table = Table.find(in: sheet, required: [["txid"], ["pair"], ["time"], ["type"], ["cost"], ["fee"], ["vol"]]) {
                return readTrades(table)
            }
        }
        return nil
    }

    private struct Leg {
        var coin: String
        var amount: Decimal
        var fee: Decimal
        var date: StatementDate.Value
        var row: Int
    }

    private func readLedger(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .kraken, cashPolicy: .followsTransactions)
        var trades: [String: [Leg]] = [:]
        var order: [String] = []

        for row in table.rows {
            // Rows without an id are requests that have not gone through.
            guard !row[table.column("txid")].isEmpty, let when = StatementDate.parse(row[table.column("time")]),
                let amount = LooseNumber.parse(row[table.column("amount")], mark: .point)
            else { continue }
            let type = row[table.column("type")].lowercased()
            let subtype = row[table.column("subtype")].lowercased()
            let coin = Self.coin(row[table.column("asset")])
            let fee = LooseNumber.parse(row[table.column("fee")], mark: .point)?.magnitudeValue ?? 0
            let reference = row[table.column("refid")]
            if coin == "KFEE" { continue }

            switch type {
            case "trade", "spend", "receive", "conversion":
                if trades[reference] == nil { order.append(reference) }
                trades[reference, default: []].append(Leg(coin: coin, amount: amount, fee: fee, date: when, row: row.number))
            case "deposit", "withdrawal", "nfttrade", "adjustment", "credit",
                "earn" where subtype == "delistingconversion", "transfer" where subtype == "delistingconversion":
                let change = amount - fee
                guard change != 0 else { continue }
                var entry = CoinTrade.movement(coin, change, reward: false, date: when, row: row.number)
                entry.externalID = row[table.column("txid")]
                statement.entries.append(entry)
            case "staking", "dividend", "reward", "invite bonus", "airdrop",
                "earn" where subtype == "reward" || subtype == "airdrop" || subtype.isEmpty && fee > 0,
                "transfer" where subtype == "airdrop" || subtype.isEmpty:
                let change = amount - fee
                guard change != 0 else { continue }
                var entry = CoinTrade.movement(coin, change, reward: true, date: when, row: row.number)
                entry.externalID = row[table.column("txid")]
                statement.entries.append(entry)
            case "earn", "transfer":
                continue  // Between spot, staking and futures wallets.
            default:
                statement.skip(row.number, "\(coin) \(type)", "Margin and other products are not supported")
            }
        }

        for reference in order {
            guard let legs = trades[reference], let first = legs.first else { continue }
            var totals: [String: (amount: Decimal, fee: Decimal)] = [:]
            for leg in legs {
                totals[leg.coin, default: (0, 0)].amount += leg.amount
                totals[leg.coin]!.fee += leg.fee
            }
            guard let gained = totals.first(where: { $0.value.amount > 0 }), let given = totals.first(where: { $0.value.amount < 0 }),
                totals.count == 2
            else {
                statement.skip(first.row, reference, "Only one side of the trade is listed")
                continue
            }
            let feeSide = gained.value.fee > 0 ? gained : given
            statement.entries += CoinTrade.entries(
                date: first.date, row: first.row, received: (gained.key, gained.value.amount), paid: (given.key, -given.value.amount),
                fee: (feeSide.key, feeSide.value.fee), reference: reference)
        }
        return statement
    }

    private func readTrades(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .kraken)
        let quotes = ["ZUSD", "ZEUR", "ZGBP", "ZCAD", "ZJPY", "ZAUD", "USDT", "USDC", "XXBT", "XETH", "USD", "EUR", "GBP", "CAD", "JPY", "AUD", "CHF", "XBT", "ETH", "DAI"]
        for row in table.rows {
            let pair = row[table.column("pair")].uppercased()
            guard let when = StatementDate.parse(row[table.column("time")]),
                let (base, quote) = CoinTrade.split(pair: pair, quotes: quotes),
                let units = LooseNumber.parse(row[table.column("vol")], mark: .point),
                let cost = LooseNumber.parse(row[table.column("cost")], mark: .point)
            else {
                statement.skip(row.number, pair, "Incomplete trade")
                continue
            }
            let isBuy = row[table.column("type")].lowercased() == "buy"
            let coins = (base: Self.coin(base), quote: Self.coin(quote))
            statement.entries += CoinTrade.entries(
                date: when, row: row.number, received: isBuy ? (coins.base, units) : (coins.quote, cost),
                paid: isBuy ? (coins.quote, cost) : (coins.base, units),
                fee: LooseNumber.parse(row[table.column("fee")], mark: .point).map { (coins.quote, $0) },
                reference: row[table.column("ordertxid")].isEmpty ? nil : row[table.column("txid")])
        }
        return statement
    }

    /// Kraken writes bitcoin as XXBT, euros as ZEUR and staked coins as DOT28.S or ETH2.S.
    static func coin(_ raw: String) -> String {
        let parts = raw.uppercased().components(separatedBy: ".")
        var code = parts[0]
        if code.count == 4 {
            let rest = String(code.dropFirst())
            if code.hasPrefix("X") && legacyCoins.contains(rest) || code.hasPrefix("Z") && Currency.isFiat(rest) { code = rest }
        }
        // Bonded staking adds the number of days before the suffix.
        if parts.count > 1, code.count > 2, code.suffix(2).allSatisfy(\.isNumber) { code.removeLast(2) }
        switch code {
        case "XBT": return "BTC"
        case "XDG": return "DOGE"
        case "ETH2": return "ETH"
        default: return code
        }
    }

    private static let legacyCoins: Set<String> = ["ETC", "ETH", "LTC", "MLN", "REP", "XBT", "XDG", "XLM", "XMR", "XRP", "ZEC"]
}
