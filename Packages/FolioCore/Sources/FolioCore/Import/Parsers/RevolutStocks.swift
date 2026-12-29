import Foundation

/// Revolut's stock trading "Account statement", as CSV or Excel and as PDF.
struct RevolutStocksParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        document.format == .pdf ? try parsePDF(document.lines) : try parseTable(document)
    }

    // MARK: Table

    private func parseTable(_ document: StatementDocument) throws -> ParsedStatement? {
        for sheet in document.sheets {
            if let table = Table.find(
                in: sheet, required: [["ticker"], ["type"], ["quantity"], ["price per share"], ["total amount"]]) {
                return read(table)
            }
            // The profit and loss report lists sales only, so it can never rebuild what is held.
            if Table.find(in: sheet, required: [["date acquired"], ["date sold"], ["cost basis"]]) != nil {
                throw ImportError.wrongExport(
                    "This is Revolut's profit and loss report, which only lists sales. In Revolut, export the Account statement for Stocks instead.")
            }
        }
        return nil
    }

    private func read(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .revolutStocks, cashPolicy: .followsTransactions)
        let date = table.column("date")
        let ticker = table.column("ticker")
        let type = table.column("type")
        let quantity = table.column("quantity")
        let price = table.column("price per share")
        let total = table.column("total amount")
        let currency = table.column("currency")

        for row in table.rows {
            guard let when = StatementDate.parse(row[date]) else {
                statement.skip(row.number, row.cells.joined(separator: " "), "No date")
                continue
            }
            let money = LooseNumber.parseMoney(row[total])
            let unit = LooseNumber.parseMoney(row[price])
            let code = row[currency].isEmpty ? money?.currency ?? unit?.currency : Currency.normalize(row[currency]).code
            add(
                to: &statement, type: row[type], symbol: row[ticker], quantity: LooseNumber.parse(row[quantity]),
                price: unit?.value, amount: money?.value, fee: 0, currency: code, date: when, row: row.number)
        }
        return statement
    }

    // MARK: PDF

    private func parsePDF(_ lines: [String]) throws -> ParsedStatement? {
        guard lines.contains(where: { $0.contains("Revolut") }) else { return nil }
        let header = "Date Symbol Type Quantity Price Side Value Fees Commission"
        guard lines.contains(where: { $0.hasSuffix(" Transactions") || $0.hasPrefix(header) }),
            lines.contains(where: { $0.contains("Portfolio breakdown") })
        else {
            if lines.contains(where: { $0.hasPrefix("Trade Confirmation") }) {
                throw ImportError.wrongExport(
                    "This is a confirmation of a single trade. In Revolut, export the Account statement for Stocks instead.")
            }
            if lines.contains(where: { $0.contains("DriveWealth") && $0.contains("Clearing") }) {
                throw ImportError.wrongExport(
                    "This is an older Revolut layout. Export the Account statement for Stocks again from the app, as Excel or PDF.")
            }
            return nil
        }

        var statement = ParsedStatement(source: .revolutStocks, cashPolicy: .followsTransactions)
        var section: String?
        var known: [String: ParsedStatement.InstrumentRef] = [:]

        for (index, line) in lines.enumerated() {
            if let match = line.firstMatch(of: /Period (\d{1,2} \w{3} \d{4}) - (\d{1,2} \w{3} \d{4})/) {
                statement.periodStart = StatementDate.parse(String(match.1)).map { Day($0.date).start }
                statement.periodEnd = StatementDate.parse(String(match.2)).map { Day($0.date).start.addingTimeInterval(86_399) }
                continue
            }
            if let match = line.firstMatch(of: /^([A-Z]{3}) (Account summary|Portfolio breakdown|Transactions)/) {
                section = String(match.1)
                continue
            }
            if let match = line.firstMatch(of: /^Cash value\* (\S+) (\S+)$/), let currency = section {
                addCash(to: &statement, opening: String(match.1), closing: String(match.2), currency: currency)
                continue
            }
            if let match = line.firstMatch(
                of: /^(\S+) (?:(.*) )?([A-Z]{2}[A-Z0-9]{9}\d) ([\d.,]+) (\S+) (\S+) [\d.,]+%$/) {
                let name = match.2.map(String.init) ?? ""
                let ref = ParsedStatement.InstrumentRef(
                    assetClass: Parsing.assetClass(fromName: name), symbol: String(match.1), name: name,
                    isin: String(match.3), currency: section)
                known[ref.symbol] = ref
                if let held = LooseNumber.parse(String(match.4)) {
                    statement.closingPositions.append(
                        .init(instrument: ref, quantity: held, price: LooseNumber.parse(String(match.5))))
                }
                continue
            }
            if let match = line.firstMatch(of: /^(\d{1,2} \w{3} \d{4} \d{2}:\d{2}:\d{2}(?: GMT| UTC)?) (.+)$/),
                let date = StatementDate.parse(String(match.1)) {
                readTransaction(String(match.2), date: date, currency: section, row: index + 1, into: &statement)
            }
        }
        statement.describeInstruments { known[$0.symbol] ?? $0 }
        return statement
    }

    private func addCash(to statement: inout ParsedStatement, opening: String, closing: String, currency: String) {
        if let start = statement.periodStart, let amount = LooseNumber.parse(opening) {
            statement.balances.append(.init(date: start, amount: amount, currency: currency))
        }
        if let end = statement.periodEnd, let amount = LooseNumber.parse(closing) {
            statement.balances.append(.init(date: end, amount: amount, currency: currency))
        }
    }

    /// Reads what follows the date, for example `LYMS Trade - Market 0.0571061 €101.04 Sell €5.77 €0.02 €0.01`
    /// or `Cash top-up €100 €0 €0`.
    private func readTransaction(
        _ text: String, date: StatementDate.Value, currency: String?, row: Int, into statement: inout ParsedStatement
    ) {
        if let match = text.firstMatch(of: /^(\S+) Trade - .+? ([\d.,]+) (\S+) (Buy|Sell) (\S+) (\S+) (\S+)$/) {
            let fee = (LooseNumber.parse(String(match.6)) ?? 0) + (LooseNumber.parse(String(match.7)) ?? 0)
            add(
                to: &statement, type: String(match.4), symbol: String(match.1), quantity: LooseNumber.parse(String(match.2)),
                price: LooseNumber.parse(String(match.3)), amount: LooseNumber.parse(String(match.5)), fee: fee,
                currency: currency, date: date, row: row)
            return
        }
        // Everything else ends in value, fees and commission.
        guard let match = text.firstMatch(of: /^(.+?) (-?\S*\d) (-?\S*\d) (-?\S*\d)$/) else {
            statement.skip(row, text, "Layout not understood")
            return
        }
        var words = match.1.split(separator: " ").map(String.init)
        var quantity: Decimal?
        if let last = words.last, last.contains(where: \.isNumber), let value = LooseNumber.parse(last), words.count > 1 {
            quantity = value
            words.removeLast()
        }
        // A ticker comes first when the row belongs to a holding.
        var symbol = ""
        if words.count > 1, let first = words.first, first == first.uppercased(), !["CASH", "ROBO"].contains(first) {
            symbol = first
            words.removeFirst()
        }
        let fee = (LooseNumber.parse(String(match.3)) ?? 0) + (LooseNumber.parse(String(match.4)) ?? 0)
        add(
            to: &statement, type: words.joined(separator: " "), symbol: symbol, quantity: quantity, price: nil,
            amount: LooseNumber.parse(String(match.2)), fee: fee, currency: currency, date: date, row: row)
    }

    // MARK: Shared

    private func add(
        to statement: inout ParsedStatement, type rawType: String, symbol: String, quantity: Decimal?, price: Decimal?,
        amount: Decimal?, fee: Decimal, currency: String?, date: StatementDate.Value, row: Int
    ) {
        let type = rawType.uppercased()
        let instrument = symbol.isEmpty ? nil : ParsedStatement.InstrumentRef(symbol: symbol, currency: currency)
        let units = quantity ?? 0
        let value = amount ?? 0
        var entry = ParsedStatement.Entry(kind: .buy, date: date.date, hasTime: date.hasTime)
        entry.instrument = instrument
        entry.currency = currency
        entry.row = row
        entry.fee = fee

        switch type {
        case _ where type.hasPrefix("BUY") || type.hasPrefix("SELL"):
            guard units > 0, instrument != nil else {
                statement.skip(row, rawType, "Trade without a quantity")
                return
            }
            entry.kind = type.hasPrefix("BUY") ? .buy : .sell
            entry.quantity = units
            entry.price = price
            entry.priceCurrency = currency
            entry.amount = value.magnitudeValue
        case _ where type.hasPrefix("DIVIDEND") && !type.contains("TAX"):
            entry.kind = .dividend
            entry.amount = value
        case _ where type.contains("DIVIDEND TAX") || type.contains("WITHHOLDING"):
            entry.kind = .tax
            entry.amount = -value
        case _ where type.contains("CASH TOP-UP") || type.contains("CASH TOP UP"):
            entry.kind = .deposit
            entry.amount = value.magnitudeValue
        case _ where type.contains("CASH WITHDRAWAL"):
            entry.kind = .withdrawal
            entry.amount = value.magnitudeValue
        case _ where type.contains("FEE"):
            entry.kind = .fee
            entry.amount = -value
        case _ where type.contains("SPLIT"):
            entry.kind = .split
            entry.quantity = units
        case _ where type.contains("INTEREST") || type.contains("COUPON"):
            entry.kind = .interest
            entry.amount = value
        case _ where type.hasPrefix("TRANSFER FROM REVOLUT"):
            // Revolut moved customers between its own companies. Nothing was bought or sold.
            if value != 0 {
                entry.kind = value > 0 ? .deposit : .withdrawal
                entry.instrument = nil
                entry.amount = value.magnitudeValue
                entry.note = "Moved between Revolut companies"
            } else {
                return
            }
        case _ where type.contains("SPINOFF") || type.contains("SPIN-OFF") || type.contains("MERGER")
            || type.contains("TRANSFER"):
            guard units != 0 else {
                statement.skip(row, rawType, "No quantity")
                return
            }
            entry.kind = units > 0 ? .transferIn : .transferOut
            entry.quantity = units.magnitudeValue
            entry.amount = type.contains("SPIN") ? 0 : nil
            entry.note = rawType.capitalized
        default:
            statement.skip(row, rawType, "Type not known")
            return
        }
        statement.entries.append(entry)
    }
}
