import Foundation

/// Interactive Brokers: the Activity Statement, the Transaction History and Flex Queries, all as CSV.
///
/// The first two hold many small tables. The first cell of each line names the table and the
/// second says whether the line is a header or data.
struct InteractiveBrokersParser: StatementParser {
    /// Tables that say the file is from Interactive Brokers and in English.
    private static let tables: Set<String> = [
        "Trades", "Dividends", "Payment In Lieu Of Dividends", "Withholding Tax", "Interest", "Deposits & Withdrawals", "Fees",
        "Transaction Fees", "Other Fees", "Corporate Actions", "Open Positions", "Cash Report", "Financial Instrument Information",
        "Net Asset Value", "Change in NAV", "Account Information", "Transaction History",
    ]

    private struct Section {
        var header: [String]
        var rows: [Table.Row]

        func column(_ title: String) -> Int? { header.firstIndex(of: title) }
    }

    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        if document.format == .pdf {
            guard document.lines.prefix(60).contains(where: { $0.contains("Interactive Brokers") }),
                document.lines.contains(where: { $0.contains("Activity Statement") })
            else { return nil }
            throw ImportError.wrongExport(
                "Interactive Brokers PDFs leave out details. In Client Portal, open Statements, choose Activity and download it as CSV.")
        }
        if let sheet = document.sheets.first, let statement = readFlexQuery(sheet) { return statement }
        let sections = split(document.sheets.first?.rows ?? [])
        guard !Self.tables.isDisjoint(with: sections.keys) else {
            guard sections["Statement"] != nil || sections.count > 3 else { return nil }
            throw ImportError.wrongExport(
                "Folio reads Interactive Brokers statements in English. Choose English as the language in Client Portal and download it again as CSV.")
        }
        if let history = sections["Transaction History"] { return readHistory(history, sections) }

        var statement = ParsedStatement(source: .interactiveBrokers, cashPolicy: .followsTransactions)
        let known = instruments(sections["Financial Instrument Information"] ?? [])
        statement.currency = fields(sections["Account Information"] ?? [])["Base Currency"]
        readPeriod(fields(sections["Statement"] ?? [])["Period"], into: &statement)

        for section in sections["Trades"] ?? [] { readTrades(section, known: known, into: &statement) }
        readCash(sections["Dividends"], kind: .dividend, known: known, into: &statement)
        readCash(sections["Payment In Lieu Of Dividends"], kind: .dividend, known: known, into: &statement)
        readCash(sections["Withholding Tax"], kind: .tax, known: known, into: &statement)
        readCash(sections["Interest"], kind: .interest, known: known, into: &statement)
        readCash(sections["Deposits & Withdrawals"], kind: .deposit, known: known, into: &statement)
        for name in ["Fees", "Transaction Fees", "Other Fees", "Sales Tax Details"] {
            readCash(sections[name], kind: .fee, known: known, into: &statement)
        }
        readCorporateActions(sections["Corporate Actions"] ?? [], known: known, into: &statement)
        readOpenPositions(sections["Open Positions"] ?? [], known: known, into: &statement)
        readEndingCash(sections["Cash Report"] ?? [], into: &statement)
        return statement
    }

    private func split(_ rows: [[String]]) -> [String: [Section]] {
        var sections: [String: [Section]] = [:]
        for (index, row) in rows.enumerated() where row.count > 2 {
            let cells = Array(row.dropFirst(2))
            switch row[1] {
            case "Header":
                let titles = cells.map { $0.trimmingCharacters(in: .whitespaces) }
                sections[row[0], default: []].append(Section(header: titles, rows: []))
            case "Data":
                guard let last = sections[row[0]]?.indices.last else { continue }
                sections[row[0]]?[last].rows.append(Table.Row(number: index + 1, cells: cells))
            default: continue  // Subtotals and totals
            }
        }
        return sections
    }

    private func fields(_ sections: [Section]) -> [String: String] {
        sections.flatMap(\.rows).reduce(into: [:]) { $0[$1[0]] = $1[1] }
    }

    private func readPeriod(_ text: String?, into statement: inout ParsedStatement) {
        guard let text else { return }
        let ends = text.components(separatedBy: " - ")
        statement.periodStart = ends.first.flatMap { StatementDate.parse($0) }.map { Day($0.date).start }
        statement.periodEnd = ends.last.flatMap { StatementDate.parse($0) }.map { Day($0.date).start.addingTimeInterval(86_399) }
    }

    // MARK: Transaction History

    /// Client Portal's plain list of everything that happened. Prices can be in another currency,
    /// but every amount is in the base currency of the account.
    private func readHistory(_ history: [Section], _ sections: [String: [Section]]) -> ParsedStatement {
        var statement = ParsedStatement(source: .interactiveBrokers, cashPolicy: .followsTransactions)
        let summary = fields(sections["Summary"] ?? [])
        statement.currency = summary["Base Currency"]
        readPeriod(fields(sections["Statement"] ?? [])["Period"], into: &statement)
        if let end = statement.periodEnd, let cash = LooseNumber.parse(summary["Ending Cash"] ?? "", mark: .point) {
            statement.balances.append(.init(date: end, amount: cash, currency: statement.currency))
        }

        for section in history {
            let date = section.column("Date")
            let description = section.column("Description")
            let type = section.column("Transaction Type")
            let symbol = section.column("Symbol")
            let quantity = section.column("Quantity")
            let price = section.column("Price")
            let priceCurrency = section.column("Price Currency")
            let gross = section.column("Gross Amount")
            let commission = section.column("Commission")
            let net = section.column("Net Amount")
            // Only the lines about dividends name the ISIN.
            let isins = section.rows.reduce(into: [String: String]()) { isins, row in
                if let named = Self.named(in: row[description]), let isin = named.isin { isins[row[symbol]] = isin }
            }

            for row in section.rows {
                guard let when = StatementDate.parse(row[date]), let value = LooseNumber.parse(row[net], mark: .point) else {
                    statement.skip(row.number, row[description], "Incomplete row")
                    continue
                }
                var entry = ParsedStatement.Entry(kind: .interest, date: when.date, hasTime: when.hasTime)
                entry.row = row.number
                entry.amount = value
                entry.note = row[description]
                let instrument: ParsedStatement.InstrumentRef? = row[symbol].contains(where: \.isLetter)
                    ? .init(symbol: row[symbol], isin: isins[row[symbol]]) : nil

                switch row[type] {
                case "Buy", "Sell":
                    guard let units = LooseNumber.parse(row[quantity], mark: .point), units != 0,
                        let paid = LooseNumber.parse(row[gross], mark: .point), var instrument
                    else {
                        statement.skip(row.number, row[description], "Incomplete trade")
                        continue
                    }
                    entry.kind = row[type] == "Buy" ? .buy : .sell
                    entry.quantity = units.magnitudeValue
                    entry.amount = paid.magnitudeValue
                    entry.fee = LooseNumber.parse(row[commission], mark: .point)?.magnitudeValue ?? 0
                    entry.note = ""
                    instrument.name = row[description].capitalizedIfShouting
                    instrument.assetClass = Parsing.assetClass(fromName: row[description])
                    if let cost = LooseNumber.parse(row[price], mark: .point) {
                        // Older files do not say what currency the price is in.
                        let isBase = (cost * units.magnitudeValue - paid.magnitudeValue).magnitudeValue <= paid.magnitudeValue / 100
                        let currency = row[priceCurrency].isEmpty ? (isBase ? statement.currency : nil) : row[priceCurrency].uppercased()
                        entry.price = currency == nil ? nil : cost
                        entry.priceCurrency = currency
                        instrument.currency = currency
                    }
                    entry.instrument = instrument
                case "Dividend", "Payment in Lieu":
                    (entry.kind, entry.instrument, entry.note) = (.dividend, instrument, "")
                case let type where type.hasSuffix("Tax Withholding"):
                    (entry.kind, entry.amount, entry.instrument) = (.tax, -value, instrument)
                case let type where type.contains("Interest"):
                    break
                case let type where type.contains("Fee") || type.contains("Tax") || type.contains("Commission"):
                    (entry.kind, entry.amount) = (.fee, -value)
                case "Deposit", "Withdrawal", "Adjustment", "Forex Trade Component", "Cash Transfer", "Electronic Fund Transfer":
                    // Changes in the value of foreign money appear here too, because the list only knows the base currency.
                    (entry.kind, entry.amount) = (value > 0 ? .deposit : .withdrawal, value.magnitudeValue)
                default:
                    statement.skip(row.number, "\(row[type]) \(row[description])", "Type not known")
                    continue
                }
                if entry.amount != 0 { statement.entries.append(entry) }
            }
        }
        return statement
    }

    /// "AAPL(US0378331005) Cash Dividend USD 0.25 per Share" names a share by its ticker and ISIN.
    /// Tickers can have a class: "BRK B(US0846707026)".
    private static func named(in text: String) -> (symbol: String, isin: String?)? {
        guard let match = text.firstMatch(of: /^([^\s(]+(?: [A-Z]{1,3})?) ?\(([A-Z0-9]+)\)/) else { return nil }
        return (String(match.1), Parsing.looksLikeISIN(String(match.2)) ? String(match.2) : nil)
    }

    // MARK: Activity Statement

    private func instruments(_ sections: [Section]) -> [String: ParsedStatement.InstrumentRef] {
        var result: [String: ParsedStatement.InstrumentRef] = [:]
        for section in sections {
            let symbol = section.column("Symbol")
            let name = section.column("Description")
            let security = section.column("Security ID")
            let exchange = section.column("Listing Exch")
            let type = section.column("Type")
            for row in section.rows {
                let isin = Parsing.looksLikeISIN(row[security]) ? row[security] : nil
                let assetClass: AssetClass? = row[type] == "ETF" ? .etf : Parsing.assetClass(fromName: row[name])
                // One line can list former tickers too: "META, FB".
                for ticker in row[symbol].components(separatedBy: ", ") {
                    result[ticker] = .init(
                        assetClass: assetClass, symbol: ticker, name: row[name].capitalizedIfShouting, isin: isin,
                        exchangeSuffix: Self.suffixes[row[exchange]])
                }
            }
        }
        return result
    }

    private func readTrades(
        _ section: Section, known: [String: ParsedStatement.InstrumentRef], into statement: inout ParsedStatement
    ) {
        let level = section.column("DataDiscriminator")
        let category = section.column("Asset Category")
        let currency = section.column("Currency")
        let symbol = section.column("Symbol")
        let time = section.column("Date/Time")
        let quantity = section.column("Quantity")
        let price = section.column("T. Price")
        let proceeds = section.column("Proceeds")
        let commission = section.column("Comm/Fee") ?? section.header.firstIndex { $0.hasPrefix("Comm in ") }
        let commissionCurrency = commission.flatMap { index -> String? in
            section.header[index].hasPrefix("Comm in ") ? String(section.header[index].dropFirst(8)) : nil
        }

        for row in section.rows where row[level] == "Order" || level == nil {
            guard let when = StatementDate.parse(row[time]), let units = LooseNumber.parse(row[quantity], mark: .point),
                let cash = LooseNumber.parse(row[proceeds], mark: .point), units != 0
            else {
                statement.skip(row.number, row[symbol], "Incomplete trade")
                continue
            }
            let code = row[currency].uppercased()
            let fee = LooseNumber.parse(row[commission], mark: .point)?.magnitudeValue ?? 0

            if row[category] == "Forex" {
                addConversion(
                    pair: row[symbol], units: units, proceeds: cash, quote: code, fee: fee,
                    feeCurrency: commissionCurrency ?? code, date: when, row: row.number, to: &statement)
                continue
            }
            guard ["Stocks", "Mutual Funds", "Funds", "Crypto", "Cryptocurrency", "Warrants"].contains(row[category]) else {
                statement.skip(row.number, "\(row[category]) \(row[symbol])", "Only shares, funds and crypto are supported")
                continue
            }
            var instrument = known[row[symbol]] ?? .init(symbol: row[symbol])
            instrument.currency = code
            if row[category].hasPrefix("Crypto") {
                instrument.assetClass = .crypto
                instrument.symbol = row[symbol].components(separatedBy: ".").first ?? row[symbol]
            } else if row[category].contains("Funds") {
                instrument.assetClass = .fund
            }
            var entry = ParsedStatement.Entry(kind: units > 0 ? .buy : .sell, date: when.date, hasTime: when.hasTime)
            entry.row = row.number
            entry.instrument = instrument
            entry.quantity = units.magnitudeValue
            entry.price = LooseNumber.parse(row[price], mark: .point)
            entry.priceCurrency = code
            entry.amount = cash == 0 ? (entry.price ?? 0) * units.magnitudeValue : cash.magnitudeValue
            entry.fee = fee
            entry.currency = code
            statement.entries.append(entry)
        }
    }

    /// Buying 1,000 EUR.USD puts in euros and takes out dollars.
    private func addConversion(
        pair: String, units: Decimal, proceeds: Decimal, quote: String, fee: Decimal, feeCurrency: String,
        date: StatementDate.Value, row: Int, to statement: inout ParsedStatement
    ) {
        guard let base = pair.components(separatedBy: ".").first, base != quote else { return }
        for (amount, currency) in [(units, base), (proceeds, quote)] {
            var entry = ParsedStatement.Entry(kind: amount > 0 ? .deposit : .withdrawal, date: date.date, hasTime: date.hasTime)
            entry.amount = amount.magnitudeValue
            entry.currency = currency
            entry.note = "Currency conversion"
            entry.row = row
            statement.entries.append(entry)
        }
        if fee > 0 {
            var entry = ParsedStatement.Entry(kind: .fee, date: date.date, hasTime: date.hasTime)
            entry.amount = fee
            entry.currency = feeCurrency
            entry.note = "Currency conversion"
            entry.row = row
            statement.entries.append(entry)
        }
    }

    private func readCash(
        _ sections: [Section]?, kind: Transaction.Kind, known: [String: ParsedStatement.InstrumentRef],
        into statement: inout ParsedStatement
    ) {
        for section in sections ?? [] {
            let currency = section.column("Currency")
            let date = section.column("Date") ?? section.column("Settle Date") ?? section.column("Date/Time")
            let description = section.column("Description")
            let amount = section.column("Amount")
            for row in section.rows {
                // Total lines have no date.
                guard let when = StatementDate.parse(row[date]), let value = LooseNumber.parse(row[amount], mark: .point),
                    value != 0
                else { continue }
                var entry = ParsedStatement.Entry(kind: kind, date: when.date, hasTime: when.hasTime)
                entry.row = row.number
                entry.currency = row[currency].uppercased()
                entry.amount = value
                switch kind {
                case .deposit:
                    entry.kind = value > 0 ? .deposit : .withdrawal
                    entry.amount = value.magnitudeValue
                case .fee, .tax:
                    entry.amount = -value
                default: break
                }
                if let named = Self.named(in: row[description]) {
                    var ref = known[named.symbol] ?? .init(symbol: named.symbol)
                    ref.isin = named.isin ?? ref.isin
                    ref.currency = ref.currency ?? entry.currency
                    entry.instrument = ref
                } else {
                    entry.note = row[description]
                }
                statement.entries.append(entry)
            }
        }
    }

    private func readCorporateActions(
        _ sections: [Section], known: [String: ParsedStatement.InstrumentRef], into statement: inout ParsedStatement
    ) {
        for section in sections {
            let currency = section.column("Currency")
            let time = section.column("Date/Time")
            let description = section.column("Description")
            let quantity = section.column("Quantity")
            for row in section.rows {
                guard let when = StatementDate.parse(row[time]), let units = LooseNumber.parse(row[quantity], mark: .point),
                    units != 0
                else { continue }
                let text = row[description]
                guard let named = Self.named(in: text) else {
                    statement.skip(row.number, text, "Corporate action not understood")
                    continue
                }
                // The shares concerned are named again in the last brackets.
                let affected = text.matches(of: /\(([^,()]+), [^()]*?, ([A-Z0-9]{9,12})\)/).last
                let symbol = affected.map { String($0.1) } ?? named.symbol
                var ref = known[symbol] ?? .init(symbol: symbol, currency: row[currency].uppercased())
                ref.currency = ref.currency ?? row[currency].uppercased()

                var entry = ParsedStatement.Entry(kind: .split, date: when.date, hasTime: when.hasTime)
                entry.row = row.number
                entry.instrument = ref
                entry.currency = row[currency].uppercased()
                entry.note = text
                if text.contains(" Split ") {
                    entry.quantity = units
                } else {
                    entry.kind = units > 0 ? .transferIn : .transferOut
                    entry.quantity = units.magnitudeValue
                    entry.amount = text.contains("Spinoff") ? 0 : nil
                }
                statement.entries.append(entry)
            }
        }
    }

    private func readOpenPositions(
        _ sections: [Section], known: [String: ParsedStatement.InstrumentRef], into statement: inout ParsedStatement
    ) {
        for section in sections {
            let level = section.column("DataDiscriminator")
            let category = section.column("Asset Category")
            let currency = section.column("Currency")
            let symbol = section.column("Symbol")
            let quantity = section.column("Quantity")
            let price = section.column("Cost Price")
            for row in section.rows where row[level] == "Summary" && row[category] == "Stocks" {
                guard let units = LooseNumber.parse(row[quantity], mark: .point) else { continue }
                var ref = known[row[symbol]] ?? .init(symbol: row[symbol])
                ref.currency = row[currency].uppercased()
                statement.closingPositions.append(
                    .init(instrument: ref, quantity: units, averageCost: LooseNumber.parse(row[price], mark: .point)))
            }
        }
    }

    private func readEndingCash(_ sections: [Section], into statement: inout ParsedStatement) {
        guard let end = statement.periodEnd else { return }
        for row in sections.flatMap(\.rows) where row[0] == "Ending Cash" && Currency.isFiat(row[1]) {
            guard let amount = LooseNumber.parse(row[2], mark: .point) else { continue }
            statement.balances.append(.init(date: end, amount: amount, currency: row[1]))
        }
    }

    // MARK: Flex Query

    /// The columns of a Flex Query are chosen by the user, so only the needed ones are asked for.
    private func readFlexQuery(_ sheet: Sheet) -> ParsedStatement? {
        if let table = Table.find(in: sheet, required: [["tradeprice"], ["quantity"], ["currencyprimary"], ["isin", "symbol"]], searching: 3) {
            return readFlexTrades(table)
        }
        if let table = Table.find(
            in: sheet, required: [["type"], ["amount"], ["currencyprimary"], ["settledate", "datetime", "date time", "reportdate"]], searching: 3) {
            return readFlexCash(table)
        }
        return nil
    }

    private func flexInstrument(_ row: Table.Row, _ table: Table) -> ParsedStatement.InstrumentRef? {
        let isin = row[table.column("isin")]
        let symbol = row[table.column("symbol")]
        guard !isin.isEmpty || !symbol.isEmpty else { return nil }
        let assetClass: AssetClass? = switch row[table.column("assetclass")] {
        case "FUND": .fund
        case "CRYPTO": .crypto
        default: Parsing.assetClass(fromName: row[table.column("description")])
        }
        return .init(
            assetClass: assetClass, symbol: assetClass == .crypto ? symbol.components(separatedBy: ".")[0] : symbol,
            name: table.column("tradeprice") == nil ? "" : row[table.column("description")].capitalizedIfShouting,
            isin: isin.isEmpty ? nil : isin, currency: row[table.column("currencyprimary")].uppercased(),
            exchangeSuffix: Self.suffixes[row[table.column("listingexchange")]])
    }

    private func readFlexTrades(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .interactiveBrokers)
        for row in table.rows {
            let time = row[table.column("datetime", "date time", "tradedate")]
            guard let when = StatementDate.parse(time.replacingOccurrences(of: ";", with: " ")),
                let units = LooseNumber.parse(row[table.column("quantity")], mark: .point), units != 0,
                let price = LooseNumber.parse(row[table.column("tradeprice")], mark: .point),
                let instrument = flexInstrument(row, table)
            else { continue }
            guard ["", "STK", "FUND", "CRYPTO", "WAR"].contains(row[table.column("assetclass")]) else {
                statement.skip(row.number, instrument.symbol, "Only shares, funds and crypto are supported")
                continue
            }
            let isSale = units < 0 || row[table.column("buy sell")].uppercased().hasPrefix("SELL")
            var entry = ParsedStatement.Entry(kind: isSale ? .sell : .buy, date: when.date, hasTime: when.hasTime)
            entry.row = row.number
            entry.instrument = instrument
            entry.quantity = units.magnitudeValue
            entry.price = price
            entry.priceCurrency = instrument.currency
            entry.currency = instrument.currency
            entry.amount = LooseNumber.parse(row[table.column("trademoney", "proceeds")], mark: .point)?.magnitudeValue ?? price * units.magnitudeValue
            entry.externalID = row[table.column("tradeid", "transactionid")].isEmpty ? nil : row[table.column("tradeid", "transactionid")]
            let feeCurrency = row[table.column("ibcommissioncurrency")]
            if feeCurrency.isEmpty || feeCurrency == instrument.currency {
                entry.fee = LooseNumber.parse(row[table.column("ibcommission")], mark: .point)?.magnitudeValue ?? 0
            }
            entry.tax = LooseNumber.parse(row[table.column("taxes")], mark: .point)?.magnitudeValue ?? 0
            statement.entries.append(entry)
        }
        return statement
    }

    private func readFlexCash(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .interactiveBrokers)
        for row in table.rows {
            let time = row[table.column("datetime", "date time", "settledate", "reportdate")]
            guard let when = StatementDate.parse(time.replacingOccurrences(of: ";", with: " ")),
                let value = LooseNumber.parse(row[table.column("amount")], mark: .point), value != 0
            else { continue }
            let type = row[table.column("type")].lowercased()
            var entry = ParsedStatement.Entry(kind: .dividend, date: when.date, hasTime: when.hasTime)
            entry.row = row.number
            entry.currency = row[table.column("currencyprimary")].uppercased()
            entry.amount = value
            entry.instrument = flexInstrument(row, table)
            // "VT(US9220427424) CASH DIVIDEND USD 0.6504 PER SHARE"
            if entry.instrument?.symbol.isEmpty ?? false, let named = Self.named(in: row[table.column("description")]) {
                entry.instrument?.symbol = named.symbol
            }
            switch type {
            case _ where type.contains("dividend"): break
            case _ where type.contains("tax"): (entry.kind, entry.amount) = (.tax, -value)
            case _ where type.contains("interest"): entry.kind = .interest
            case _ where type.contains("deposit") || type.contains("withdrawal"):
                (entry.kind, entry.amount, entry.instrument) = (value > 0 ? .deposit : .withdrawal, value.magnitudeValue, nil)
            case _ where type.contains("fee") || type.contains("commission"): (entry.kind, entry.amount) = (.fee, -value)
            default:
                statement.skip(row.number, row[table.column("type")], "Type not known")
                continue
            }
            statement.entries.append(entry)
        }
        return statement
    }

    private static let suffixes: [String: String] = [
        "NASDAQ": "", "NYSE": "", "ARCA": "", "AMEX": "", "BATS": "", "PINK": "", "IBIS": ".DE", "IBIS2": ".DE",
        "FWB": ".F", "LSE": ".L", "LSEETF": ".L", "LSEIOB1": ".L", "AEB": ".AS", "SBF": ".PA", "BVME": ".MI",
        "BVME.ETF": ".MI", "BM": ".MC", "EBS": ".SW", "VSE": ".VI", "ENEXT.BE": ".BR", "SFB": ".ST", "OSE": ".OL",
        "CPH": ".CO", "HEX": ".HE", "WSE": ".WA", "PRA": ".PR", "TSE": ".TO", "SEHK": ".HK", "TSEJ": ".T", "ASX": ".AX",
    ]
}
