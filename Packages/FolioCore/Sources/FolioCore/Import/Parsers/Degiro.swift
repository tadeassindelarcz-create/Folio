import Foundation

/// Degiro's "Transactions" export, as CSV or Excel and as PDF.
///
/// Titles follow the customer's language and currency columns have no title at all, but the order is
/// always the same, so columns are found by their place after the ISIN.
struct DegiroTransactionsParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        guard var statement = document.format == .pdf ? parsePDF(document.lines) : parseTable(document) else { return nil }
        statement.entries = joiningSplits(statement.entries)
        return statement
    }

    /// Degiro books a split as a sale of every old share and a purchase of the new ones, at the same moment and for the
    /// same money. Taken as they are, they would add a gain that nobody made.
    private func joiningSplits(_ entries: [ParsedStatement.Entry]) -> [ParsedStatement.Entry] {
        struct Moment: Hashable { var date: Date; var isin: String? }
        var result = entries
        for (_, pair) in Dictionary(grouping: entries.indices, by: { Moment(date: entries[$0].date, isin: entries[$0].instrument?.isin) }) where pair.count == 2 {
            guard let out = pair.first(where: { entries[$0].kind == .sell }), let back = pair.first(where: { entries[$0].kind == .buy }),
                let value = entries[out].amount, value > 0, entries[out].fee == 0, entries[back].fee == 0,
                let cost = entries[back].amount, (cost - value).magnitudeValue <= value / 1000, entries[out].quantity != entries[back].quantity
            else { continue }
            result[back].kind = .split
            result[back].quantity = entries[back].quantity - entries[out].quantity
            result[back].amount = nil
            result[back].price = nil
            result[out].quantity = 0
        }
        return result.filter { $0.quantity != 0 }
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

    /// A trade in the PDF: date, time, product, ISIN, exchange, sometimes a venue, and then the figures.
    private func parsePDF(_ lines: [String]) -> ParsedStatement? {
        guard lines.contains(where: { $0.uppercased().contains("DEGIRO") }) else { return nil }
        let trades = lines.enumerated().compactMap { index, line in
            line.wholeMatch(
                of: /(\d{2}-\d{2}-\d{4}) (\d{2}:\d{2}) (.+?) ([A-Z]{2}[A-Z0-9]{9}\d) ([A-Z]{3}) (?:\d*[A-Z][A-Z0-9]* )?(-?\d.*)/)
                .map { (row: index + 1, match: $0) }
        }
        guard !trades.isEmpty else { return nil }

        var statement = ParsedStatement(source: .degiro)
        let mark = LooseNumber.detectMark(in: trades.flatMap { $0.match.6.split(separator: " ").map(String.init) })
        // Some layouts name the account's currency only in the title: "Value EUR", "Gesamt CHF", "locale CHF".
        let titles = /(?:Value|Total|Wert|Gesamt|Valor|Valore|Totale|Montant|locale|Hodnota|Celkem|Waarde|Totaal|Suma|Razem) ([A-Z]{3})\b/
        let headerCurrency = lines.lazy.compactMap { $0.firstMatch(of: titles) }.map { String($0.1) }.first(where: Currency.isFiat)

        for (row, match) in trades {
            guard let when = StatementDate.parse("\(match.1) \(match.2)", order: .dayFirst),
                let figures = figures(in: String(match.6), mark: mark), figures.units != 0
            else {
                statement.skip(row, String(match.3), "Incomplete row")
                continue
            }
            let money = figures.money
            add(
                to: &statement, date: when, product: name(String(match.3), continuedIn: lines[row...]), isin: String(match.4),
                exchange: String(match.5), units: figures.units, price: money[0].value,
                priceCurrency: Currency.normalize(money[0].currency ?? "EUR"), value: money[2].value, total: money.last?.value,
                currency: money[2].currency ?? headerCurrency, reference: nil, row: row)
        }
        return statement
    }

    /// Long product names run on into the next lines, in capitals like the first part.
    private func name(_ start: String, continuedIn lines: ArraySlice<String>) -> String {
        let rest = lines.prefix(2).prefix { line in
            line == line.uppercased() && line.contains(where: \.isLetter) && line.prefixMatch(of: /\d{2}-\d{2}-\d{4}/) == nil
        }
        return ([start] + rest).joined(separator: " ")
    }

    /// Quantity, then price, local value, value, rate, fees and total.
    private struct Figures {
        var units: Decimal
        var money: [LooseNumber.Money]

        /// How far the quantity times the price is from the local value.
        var mismatch: Decimal { (units.magnitudeValue * money[0].value - money[1].value.magnitudeValue).magnitudeValue }
    }

    /// Reads "16 64,82 USD -1.037,12 USD …" and, in older files, "-3 EUR 65,00 EUR 195,00 …". Some languages
    /// leave a space between thousands. "2 587,90 EUR -1 175,80 EUR" could then start with 2 or with 2587, so
    /// the reading whose quantity and price give the value is the right one.
    private func figures(in text: String, mark: DecimalMark?) -> Figures? {
        let words = text.split(separator: " ").map(String.init)
        guard let code = words.firstIndex(where: { $0.contains(where: \.isLetter) }), code > 0 else { return nil }
        func number(_ part: ArraySlice<String>) -> Decimal? {
            let whole = joiningThousands(part)
            return whole.count == 1 ? LooseNumber.parse(whole[0], mark: mark) : nil
        }

        var readings: [Figures] = []
        if let units = number(words[..<code]) {
            readings.append(Figures(units: units, money: amounts(in: words[code...], codeFirst: true, mark: mark)))
        }
        for split in 1..<code where number(words[split..<code]) != nil {
            guard let units = number(words[..<split]) else { continue }
            readings.append(Figures(units: units, money: amounts(in: words[split...], codeFirst: false, mark: mark)))
        }
        return readings.filter { $0.money.count >= 3 }.min { $0.mismatch < $1.mismatch }
    }

    private func amounts(in words: ArraySlice<String>, codeFirst: Bool, mark: DecimalMark?) -> [LooseNumber.Money] {
        var result: [LooseNumber.Money] = []
        var pending: String?
        for word in joiningThousands(words) {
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

    /// Puts "-1" and "175,80" back together.
    private func joiningThousands(_ words: ArraySlice<String>) -> [String] {
        words.reduce(into: []) { result, word in
            if let last = result.last, last.wholeMatch(of: /-?\d{1,3}(?: \d{3})*/) != nil,
                word.wholeMatch(of: /\d{3}(?:[.,]\d+)?/) != nil {
                result[result.count - 1] = last + " " + word
            } else {
                result.append(word)
            }
        }
    }

    private func add(
        to statement: inout ParsedStatement, date: StatementDate.Value, product: String, isin: String, exchange: String,
        units: Decimal, price: Decimal?, priceCurrency: (code: String, scale: Decimal), value: Decimal?, total: Decimal?,
        currency: String?, reference: String?, row: Int
    ) {
        // Options are named after their strike and expiry: "MTS C20.00 19MAR21".
        guard exchange != "ERX", product.firstMatch(of: /\ [CP]\d+\.\d+ \d{2}[A-Z]{3}\d{2}/) == nil else {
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
            // Date, time, value date (not in old files), product, ISIN, description, rate, change, –, balance, –, order
            guard let index = sheet.rows.prefix(10).firstIndex(where: { row in
                guard row.count >= 10, let isin = row.prefix(5).firstIndex(where: { HeaderText.fold($0) == "isin" }) else { return false }
                return isin >= 3 && row.count > isin + 6 && row[isin + 4].isEmpty && row[isin + 6].isEmpty
            }) else { continue }
            let table = Table(sheet: sheet, headerRow: index)
            let isin = table.header.firstIndex(of: "isin")!
            let mark = LooseNumber.detectMark(in: table.samples([isin + 4, isin + 6]))
            var statement = Self.empty
            for row in table.rows {
                guard let when = StatementDate.parse("\(row[0]) \(row[1])", order: .dayFirst) else { continue }
                add(
                    to: &statement, date: when, product: row[isin - 1], isin: row[isin], text: row[isin + 1],
                    change: LooseNumber.parse(row[isin + 4], mark: mark), changeCurrency: row[isin + 3],
                    balance: LooseNumber.parse(row[isin + 6], mark: mark), balanceCurrency: row[isin + 5], row: row.number)
            }
            return statement
        }
        return nil
    }

    /// `22-03-2021 07:39 19-03-2021 MANULIFE FINANCIAL COR CA56501R1064 Dividend CAD 18.20 CAD 13.65`
    ///
    /// Old files have no value date, and some languages leave a space between thousands.
    private func parsePDF(_ lines: [String]) -> ParsedStatement? {
        guard lines.contains(where: { $0.uppercased().contains("DEGIRO") }) else { return nil }
        let row = /(\d{2}-\d{2}-\d{4} \d{2}:\d{2})(?: \d{2}-\d{2}-\d{4})? (.*?)(?: ([A-Z]{3}) (-?\d[\d.,'’]*(?: \d{3}(?:[.,]\d+)?)*))? ([A-Z]{3}) (-?\d[\d.,'’]*(?: \d{3}(?:[.,]\d+)?)*)/
        let matches = lines.enumerated().compactMap { index, line in line.wholeMatch(of: row).map { (row: index + 1, match: $0) } }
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
        guard !mentions(["transaktionsgebuhr", "transactiekosten", "transaction fee"]) else { return }
        let isTax = mentions(["tax", "belasting", "steuer", "impot", "impuest", "impost", "retenc", "ritenuta", "podatek", "skat", "taks", "stamp duty"])
            || folded.split(separator: " ").contains("dan")

        // "Buy 5 Taxi Corp@12 EUR" is no tax, and only trades have figures in their text.
        if mentions(["divid", "dywidend"]) || isTax && entry.instrument != nil && !folded.contains(where: \.isNumber) {
            entry.kind = isTax ? .tax : .dividend
            entry.amount = isTax ? -change : change
        } else if mentions(["kapitalruckzahlung", "return of capital", "capital return"]) {
            entry.amount = change
            entry.note = text
        } else if mentions(["fondsausschuttung", "fund distribution"]) {
            // The money market fund that cash used to sit in.
            (entry.kind, entry.amount, entry.instrument) = (.interest, change, nil)
        } else if entry.instrument == nil, mentions(["interest", "rente", "zins", "interet", "interes", "urok", "odsetki", "juros"]) {
            entry.kind = .interest
            entry.amount = change
        } else if mentions(["adr gdr"]) || entry.instrument == nil
            && mentions(["fee", "kosten", "gebuhr", "frais", "comision", "costi", "poplatek", "oplata", "comissao", "handelsmodalit", "einrichtung von"]) {
            entry.kind = .fee
            entry.amount = -change
            entry.note = text
        } else {
            return
        }
        statement.entries.append(entry)
    }
}
