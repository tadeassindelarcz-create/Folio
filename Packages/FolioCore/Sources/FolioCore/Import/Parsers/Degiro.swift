import Foundation

/// Degiro's "Transactions" export, as CSV or Excel and as PDF.
///
/// Titles follow the customer's language and currency columns have no title at all, but the order is
/// always the same, so columns are found by their place after the ISIN.
struct DegiroTransactionsParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        document.format == .pdf ? parsePDF(document.lines) : parseTable(document)
    }

    private func parseTable(_ document: StatementDocument) -> ParsedStatement? {
        for sheet in document.sheets {
            guard let index = sheet.rows.prefix(10).firstIndex(where: { row in
                row.count >= 16 && HeaderText.fold(row[3]) == "isin" && Self.dateTitles.contains(HeaderText.fold(row[0]))
            }) else { continue }
            return read(Table(sheet: sheet, headerRow: index))
        }
        return nil
    }

    private static let dateTitles: Set<String> = ["date", "datum", "fecha", "data", "dato", "paivamaara", "imerominia"]

    private func read(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .degiro)
        let isAutoFX = table.header.contains { $0.hasPrefix("autofx") }
        let order = table.header.lastIndex { $0.contains("order") }
        let mark = LooseNumber.detectMark(in: table.samples([7, 9, 11]))

        for row in table.rows {
            guard let day = StatementDate.parse("\(row[0]) \(row[1])", order: .dayFirst), Parsing.looksLikeISIN(row[3]),
                let units = LooseNumber.parse(row[6], mark: mark), units != 0
            else {
                // Long names run on into a second line that has nothing else in it.
                if !row[0].isEmpty { statement.skip(row.number, row[2], "Incomplete row") }
                continue
            }
            let priceCurrency = Currency.normalize(row[8])
            let value: Decimal?
            let total: Decimal?
            let currency: String?
            if isAutoFX {
                // Newer layout: value, rate, AutoFX fee, other fees and total, all in the account currency.
                value = LooseNumber.parse(row[11], mark: mark)
                total = LooseNumber.parse(row[15], mark: mark)
                currency = table.header[11].split(separator: " ").last.map { $0.uppercased() }.flatMap { Currency.isFiat($0) ? $0 : nil }
            } else {
                value = LooseNumber.parse(row[11], mark: mark)
                total = LooseNumber.parse(row[16], mark: mark)
                currency = row[12].isEmpty ? nil : row[12].uppercased()
            }
            add(
                to: &statement, date: day, product: row[2], isin: row[3], exchange: row[4], units: units,
                price: LooseNumber.parse(row[7], mark: mark), priceCurrency: priceCurrency, value: value, total: total,
                currency: currency, reference: row[order].isEmpty ? nil : row[order], row: row.number)
        }
        return statement
    }

    /// A trade in the PDF: date, time, product, ISIN, exchange, sometimes a venue, quantity, and then
    /// price, local value, value, rate, fees and total. Older files write "EUR 30,00", newer ones "30,00 EUR".
    private func parsePDF(_ lines: [String]) -> ParsedStatement? {
        guard lines.contains(where: { $0.uppercased().contains("DEGIRO") }) else { return nil }
        let trades = lines.enumerated().compactMap { index, line in
            line.wholeMatch(
                of: /(\d{2}-\d{2}-\d{4}) (\d{2}:\d{2}) (.+?) ([A-Z]{2}[A-Z0-9]{9}\d) ([A-Z]{3}) (?:[A-Z0-9]{4} )?(-?[\d.,]+) ((?:[A-Z]{3} )?-?[\d.,]+ .+)/)
                .map { (row: index + 1, match: $0) }
        }
        guard !trades.isEmpty else { return nil }

        var statement = ParsedStatement(source: .degiro)
        let mark = LooseNumber.detectMark(in: trades.flatMap { $0.match.7.split(separator: " ").map(String.init) })
        let headerCurrency = lines.lazy.compactMap { $0.firstMatch(of: /(?:Value|Total|Wert|Gesamt|Hodnota|Celkem|Totaal) ([A-Z]{3})\b/) }
            .map { String($0.1) }.first(where: Currency.isFiat)

        for (row, match) in trades {
            let money = amounts(in: String(match.7), mark: mark)
            guard let when = StatementDate.parse("\(match.1) \(match.2)", order: .dayFirst), money.count >= 3,
                let units = LooseNumber.parse(String(match.6), mark: mark), units != 0
            else { continue }
            add(
                to: &statement, date: when, product: String(match.3), isin: String(match.4), exchange: String(match.5),
                units: units, price: money[0].value, priceCurrency: Currency.normalize(money[0].currency ?? "EUR"),
                value: money[2].value, total: money.last?.value, currency: money[2].currency ?? headerCurrency, reference: nil, row: row)
        }
        return statement
    }

    private func amounts(in text: String, mark: DecimalMark?) -> [LooseNumber.Money] {
        let words = text.split(separator: " ").map(String.init)
        let codeFirst = words.first?.first?.isLetter ?? false
        var result: [LooseNumber.Money] = []
        var pending: String?
        for word in words {
            if let value = LooseNumber.parse(word, mark: mark) {
                result.append(.init(value: value, currency: pending))
                pending = nil
            } else if codeFirst {
                pending = word
            } else if !result.isEmpty {
                result[result.count - 1].currency = word
            }
        }
        return result
    }

    private func add(
        to statement: inout ParsedStatement, date: StatementDate.Value, product: String, isin: String, exchange: String,
        units: Decimal, price: Decimal?, priceCurrency: (code: String, scale: Decimal), value: Decimal?, total: Decimal?,
        currency: String?, reference: String?, row: Int
    ) {
        guard exchange != "ERX" else {
            statement.skip(row, product, "Options and futures are not supported")
            return
        }
        var entry = ParsedStatement.Entry(kind: units > 0 ? .buy : .sell, date: date.date, hasTime: date.hasTime)
        entry.row = row
        entry.instrument = .init(
            assetClass: Parsing.assetClass(fromName: product), symbol: "", name: product.capitalizedIfShouting, isin: isin,
            currency: priceCurrency.code, exchangeSuffix: Self.suffixes[exchange])
        entry.quantity = units.magnitudeValue
        entry.price = price.map { $0 * priceCurrency.scale }
        entry.priceCurrency = priceCurrency.code
        entry.amount = value?.magnitudeValue
        if let value, let total { entry.fee = (value - total).magnitudeValue }
        entry.currency = currency
        // An order filled in parts repeats its number, so the size is needed to tell the parts apart.
        entry.externalID = reference.map { "\($0)#\(units.plainText)@\(price?.plainText ?? "")" }
        statement.entries.append(entry)
    }

    static let suffixes: [String: String] = [
        "NDQ": "", "NSY": "", "ASE": "", "XET": ".DE", "TDG": ".DE", "FRA": ".F", "EAM": ".AS", "EPA": ".PA", "EBR": ".BR",
        "ELI": ".LS", "MIL": ".MI", "MAD": ".MC", "LSE": ".L", "WSE": ".WA", "PRA": ".PR", "SWX": ".SW", "OMX": ".ST",
        "CPH": ".CO", "OSL": ".OL", "HSE": ".HE", "VIE": ".VI", "TOR": ".TO", "HKS": ".HK", "ASX": ".AX", "TSE": ".T",
    ]
}

/// Degiro's "Account" export: dividends, deposits, fees and the cash balance.
struct DegiroAccountParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        if document.format == .pdf { return parsePDF(document.lines) }
        for sheet in document.sheets {
            // Date, time, value date, product, ISIN, description, rate, change, –, balance, –, order
            guard let index = sheet.rows.prefix(10).firstIndex(where: { row in
                (11...13).contains(row.count) && HeaderText.fold(row[4]) == "isin" && row[8].isEmpty && row[10].isEmpty
            }) else { continue }
            let table = Table(sheet: sheet, headerRow: index)
            let mark = LooseNumber.detectMark(in: table.samples([8, 10]))
            var statement = Self.empty
            for row in table.rows {
                guard let when = StatementDate.parse("\(row[0]) \(row[1])", order: .dayFirst) else { continue }
                add(
                    to: &statement, date: when, product: row[3], isin: row[4], text: row[5],
                    change: LooseNumber.parse(row[8], mark: mark), changeCurrency: row[7],
                    balance: LooseNumber.parse(row[10], mark: mark), balanceCurrency: row[9], row: row.number)
            }
            return statement
        }
        return nil
    }

    /// `22-03-2021 07:39 19-03-2021 MANULIFE FINANCIAL COR CA56501R1064 Dividend CAD 18.20 CAD 13.65`
    private func parsePDF(_ lines: [String]) -> ParsedStatement? {
        guard lines.contains(where: { $0.uppercased().contains("DEGIRO") }) else { return nil }
        let matches = lines.enumerated().compactMap { index, line in
            line.wholeMatch(
                of: /(\d{2}-\d{2}-\d{4} \d{2}:\d{2}) \d{2}-\d{2}-\d{4} (.*?)(?: ([A-Z]{3}) (-?[\d.,]+))? ([A-Z]{3}) (-?[\d.,]+)/)
                .map { (row: index + 1, match: $0) }
        }
        guard !matches.isEmpty else { return nil }
        let mark = LooseNumber.detectMark(in: matches.map { String($0.match.6) })
        var statement = Self.empty
        for (row, match) in matches {
            guard let when = StatementDate.parse(String(match.1), order: .dayFirst) else { continue }
            let text = String(match.2)
            let isin = Parsing.isin(in: text) ?? ""
            let parts = isin.isEmpty ? ["", text] : text.components(separatedBy: isin)
            add(
                to: &statement, date: when, product: parts[0].trimmingCharacters(in: .whitespaces), isin: isin,
                text: parts.dropFirst().joined(separator: " "), change: match.4.flatMap { LooseNumber.parse(String($0), mark: mark) },
                changeCurrency: match.3.map(String.init) ?? "", balance: LooseNumber.parse(String(match.6), mark: mark),
                balanceCurrency: String(match.5), row: row)
        }
        return statement
    }

    private static var empty: ParsedStatement { ParsedStatement(source: .degiroAccount) }

    /// Sweeps to the linked bank account, currency exchange and trades are left out: the balance column
    /// covers the money, and the Transactions export has the trades.
    private func add(
        to statement: inout ParsedStatement, date: StatementDate.Value, product: String, isin: String, text: String,
        change: Decimal?, changeCurrency: String, balance: Decimal?, balanceCurrency: String, row: Int
    ) {
        if let balance, !balanceCurrency.isEmpty {
            statement.balances.append(.init(date: date.date, amount: balance, currency: balanceCurrency.uppercased()))
        }
        guard let change, change != 0, !changeCurrency.isEmpty else { return }
        let folded = HeaderText.fold(text)

        var entry = ParsedStatement.Entry(kind: .dividend, date: date.date, hasTime: date.hasTime)
        entry.row = row
        entry.currency = changeCurrency.uppercased()
        if Parsing.looksLikeISIN(isin) {
            entry.instrument = .init(
                assetClass: Parsing.assetClass(fromName: product), symbol: "", name: product.capitalizedIfShouting, isin: isin,
                currency: entry.currency)
        }
        func mentions(_ words: [String]) -> Bool { words.contains(where: folded.contains) }

        if mentions(["divid", "dywidend"]) {
            let isTax = mentions(["tax", "belasting", "steuer", "impot", "impuesto", "ritenuta", "podatek", " dan", "imposto"])
            entry.kind = isTax ? .tax : .dividend
            entry.amount = isTax ? -change : change
        } else if entry.instrument == nil, mentions(["interest", "rente", "zins", "interet", "interes", "urok", "odsetki", "juros"]) {
            entry.kind = .interest
            entry.amount = change
        } else if entry.instrument == nil,
            mentions(["fee", "kosten", "gebuhr", "frais", "comision", "costi", "poplatek", "oplata", "comissao"]) {
            entry.kind = .fee
            entry.amount = -change
            entry.note = text
        } else {
            return
        }
        statement.entries.append(entry)
    }
}
