import Foundation

/// Revolut's crypto statement.
struct RevolutCryptoParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        document.format == .pdf ? parsePDF(document.lines) : parseTable(document)
    }

    private func parseTable(_ document: StatementDocument) -> ParsedStatement? {
        for sheet in document.sheets {
            guard let table = Table.find(
                in: sheet, required: [["symbol"], ["type"], ["quantity"], ["price"], ["value"], ["fees"], ["date"]])
            else { continue }
            var statement = ParsedStatement(source: .revolutCrypto)
            let columns = (
                symbol: table.column("symbol"), type: table.column("type"), quantity: table.column("quantity"),
                price: table.column("price"), value: table.column("value"), fees: table.column("fees"),
                date: table.column("date")
            )
            for row in table.rows {
                add(
                    to: &statement, symbol: row[columns.symbol], type: row[columns.type], quantity: row[columns.quantity],
                    price: LooseNumber.parseMoney(row[columns.price]), value: LooseNumber.parseMoney(row[columns.value]),
                    fee: LooseNumber.parseMoney(row[columns.fees]), date: row[columns.date], row: row.number)
            }
            return statement
        }
        return nil
    }

    /// The PDF has the same columns as the CSV: `BTC Buy 0.00123 €25,000.00 €30.75 €0.46 Jan 2, 2024, 3:04:05 PM`.
    private func parsePDF(_ lines: [String]) -> ParsedStatement? {
        guard lines.contains(where: { $0.contains("Revolut") }),
            lines.contains(where: { HeaderText.fold($0).contains("symbol type quantity price value fees date") })
        else { return nil }
        var statement = ParsedStatement(source: .revolutCrypto)
        for (index, line) in lines.enumerated() {
            guard let match = line.firstMatch(
                of: /^([A-Z0-9]{2,10}) ([A-Z][A-Za-z ]+?) (-?[\d.,]+)(?: (.*?))? (\w{3,9} \d{1,2}, \d{4},? \d{1,2}:\d{2}.*|\d{1,2} \w{3,9} \d{4},? \d{1,2}:\d{2}.*)$/)
            else { continue }
            let money = moneyAmounts(in: match.4.map(String.init) ?? "")
            add(
                to: &statement, symbol: String(match.1), type: String(match.2), quantity: String(match.3),
                price: money.count > 0 ? money[0] : nil, value: money.count > 1 ? money[1] : nil,
                fee: money.count > 2 ? money[2] : nil, date: String(match.5), row: index + 1)
        }
        return statement
    }

    private func moneyAmounts(in text: String) -> [LooseNumber.Money] {
        text.matches(of: /(?:[A-Z]{0,3}[$€£¥₹]|[A-Z]{3} )?-?\d[\d.,]*(?: (?:[A-Z]{3}|Kč|zł|Ft|lei|kr))?/)
            .compactMap { LooseNumber.parseMoney(String($0.output)) }
    }

    private func add(
        to statement: inout ParsedStatement, symbol: String, type rawType: String, quantity: String,
        price: LooseNumber.Money?, value: LooseNumber.Money?, fee: LooseNumber.Money?, date: String, row: Int
    ) {
        guard let when = StatementDate.parse(date), let units = LooseNumber.parse(quantity), units != 0, !symbol.isEmpty
        else {
            statement.skip(row, "\(symbol) \(rawType)", "Incomplete row")
            return
        }
        let type = rawType.lowercased()
        var entry = ParsedStatement.Entry(kind: .buy, date: when.date, hasTime: when.hasTime)
        entry.row = row
        entry.instrument = .init(assetClass: .crypto, symbol: symbol.uppercased())
        entry.quantity = units.magnitudeValue
        entry.price = price?.value
        entry.priceCurrency = price?.currency
        entry.amount = value?.value.magnitudeValue
        entry.fee = fee?.value.magnitudeValue ?? 0
        entry.currency = value?.currency ?? price?.currency ?? fee?.currency

        switch type {
        case _ where type.hasPrefix("buy"): entry.kind = .buy
        case _ where type.hasPrefix("sell"): entry.kind = .sell
        case _ where type.contains("reward") || type.contains("airdrop") || type.contains("cashback"):
            entry.kind = .reward
        case "stake", "unstake":
            return  // Staked coins are still held.
        case "receive": entry.kind = .transferIn
        case "send": entry.kind = .transferOut
        case _ where type.contains("payment") || type.contains("spend"):
            entry.kind = .sell
            entry.note = rawType
        default:
            statement.skip(row, "\(symbol) \(rawType)", "Type not known")
            return
        }
        // Rewards carry no price, so there is no currency to state them in.
        if entry.currency == nil { entry.currency = "USD" }
        statement.entries.append(entry)
    }
}

/// Revolut's "Flexible Cash Funds" statement: units of a money market fund that stay at a price of one.
struct RevolutSavingsParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        for sheet in document.sheets {
            guard let table = Table.find(
                in: sheet, required: [["date"], ["description"], ["price per share"], ["quantity of shares"]]),
                let value = table.column(startingWith: "value")
            else { continue }

            var statement = ParsedStatement(source: .revolutSavings)
            let currency = table.header[value].split(separator: " ").last.map { $0.uppercased() }
                .flatMap { Currency.isFiat($0) ? $0 : nil }
            let date = table.column("date")
            let description = table.column("description")
            let units = table.column("quantity of shares")
            let price = table.column("price per share")
            // "1.600,00" can stand next to a price of "1.00", so the price says nothing about the other columns.
            let mark = LooseNumber.detectMark(in: table.samples([value, units]))

            for row in table.rows {
                guard let when = StatementDate.parse(row[date]), let amount = LooseNumber.parseMoney(row[value], mark: mark) else {
                    statement.skip(row.number, row[description], "Incomplete row")
                    continue
                }
                let text = row[description]
                let folded = text.lowercased()
                let code = amount.currency ?? currency
                let isin = Parsing.isin(in: text)
                var entry = ParsedStatement.Entry(kind: .buy, date: when.date, hasTime: when.hasTime)
                entry.row = row.number
                entry.currency = code
                entry.instrument = .init(
                    assetClass: .fund, symbol: "Flexible \(code ?? "")".trimmingCharacters(in: .whitespaces),
                    name: "Revolut Flexible Cash Fund \(code ?? "")".trimmingCharacters(in: .whitespaces),
                    isin: isin, currency: code)

                if folded.hasPrefix("interest paid") || folded.hasPrefix("return paid") {
                    entry.kind = .dividend
                    entry.amount = amount.value
                } else if folded.contains("fee") {
                    entry.kind = .fee
                    entry.amount = amount.value.magnitudeValue
                } else if folded.contains("tax") {
                    entry.kind = .tax
                    entry.amount = amount.value.magnitudeValue
                } else if folded.hasPrefix("buy") || folded.hasPrefix("sell") {
                    entry.kind = folded.hasPrefix("sell") ? .sell : .buy
                    entry.amount = amount.value.magnitudeValue
                    entry.quantity = LooseNumber.parse(row[units], mark: mark)?.magnitudeValue ?? amount.value.magnitudeValue
                    entry.price = LooseNumber.parse(row[price]) ?? 1
                    entry.priceCurrency = code
                } else if folded.contains("reinvested") || folded.contains("withdrawn") {
                    continue  // Where the return went. A purchase for it has a row of its own.
                } else {
                    statement.skip(row.number, text, "Type not known")
                    continue
                }
                statement.entries.append(entry)
            }
            return statement
        }
        return nil
    }
}

/// Revolut's everyday account statement. Only the running balance is used; payments are not stored.
struct RevolutAccountParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        document.format == .pdf ? parsePDF(document.lines) : parseTable(document)
    }

    /// The export follows the language of the app, so the order of columns is used when the titles are foreign.
    private static let titles: [[String]] = [
        ["type", "typ", "art", "tipo", "tipas"],
        ["product", "produkt", "produit", "producto", "prodotto", "produto"],
    ]

    private func parseTable(_ document: StatementDocument) -> ParsedStatement? {
        for sheet in document.sheets {
            guard let header = sheet.rows.first?.map(HeaderText.fold), header.count == 10,
                Self.titles[0].contains(header[0]), Self.titles[1].contains(header[1])
            else { continue }
            var statement = ParsedStatement(source: .revolutAccount)
            let table = Table(sheet: sheet, headerRow: 0)
            for row in table.rows {
                // Type, product, started, completed, description, amount, fee, currency, state, balance
                guard let balance = LooseNumber.parse(row[9]), let when = StatementDate.parse(row[3]) else {
                    continue  // Pending and reverted payments have neither.
                }
                statement.balances.append(
                    .init(date: when.date, amount: balance, currency: row[7].uppercased(), pocket: row[1]))
            }
            return statement
        }
        return nil
    }

    private func parsePDF(_ lines: [String]) -> ParsedStatement? {
        guard lines.contains(where: { $0.contains("Revolut") }),
            lines.contains(where: { HeaderText.fold($0).hasSuffix("money out money in balance") })
        else { return nil }
        var statement = ParsedStatement(source: .revolutAccount)
        var currency: String?
        for line in lines {
            if let match = line.firstMatch(of: /^([A-Z]{3}) Statement/) { currency = String(match.1) }
            // Date, description, one amount in or out, then the balance.
            guard let match = line.firstMatch(
                of: /^(\w{3} \d{1,2}, \d{4}|\d{1,2} \w{3} \d{4}) .*?(-?\S*\d[\d.,]*(?: [A-Z]{3}| Kč| zł)?) (-?\S*\d[\d.,]*(?: [A-Z]{3}| Kč| zł)?)$/),
                let when = StatementDate.parse(String(match.1)),
                LooseNumber.parseMoney(String(match.2)) != nil,
                let balance = LooseNumber.parseMoney(String(match.3))
            else { continue }
            statement.balances.append(
                .init(date: when.date, amount: balance.value, currency: balance.currency ?? currency, pocket: "Current"))
        }
        return statement
    }
}
