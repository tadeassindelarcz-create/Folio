import Foundation

/// Trading 212's history export (CSV) and its activity statement (PDF).
struct Trading212Parser: StatementParser {
    private static let totals = ["total", "total eur", "total gbp", "total usd", "total czk", "total pln"]

    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        document.format == .pdf ? parsePDF(document.lines) : parseTable(document)
    }

    // MARK: CSV

    private func parseTable(_ document: StatementDocument) -> ParsedStatement? {
        for sheet in document.sheets {
            let start = [["action"], ["time", "time utc"]]
            // An export of cash alone leaves out every column about shares.
            guard let table = Table.find(in: sheet, required: start + [["isin"], ["ticker"], ["no of shares"], ["price share"]])
                ?? Table.find(in: sheet, required: start + [["id"], ["total"], ["currency total"]])
            else { continue }
            return read(table)
        }
        return nil
    }

    private func read(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .trading212, cashPolicy: .followsTransactions)
        let action = table.column("action")
        let time = table.column("time", "time utc")
        let isin = table.column("isin")
        let ticker = table.column("ticker")
        let name = table.column("name")
        let shares = table.column("no of shares")
        let price = table.column("price share")
        let priceCurrency = table.column("currency price share")
        let total = table.column(Self.totals)
        let totalCurrency = table.column("currency total")
        let identifier = table.column("id")
        let notes = table.column("notes")

        // Every column that takes money out of a trade. Its currency has a column of its own or, in older files, is in the title.
        let costTitles = [
            "currency conversion fee", "stamp duty reserve tax", "stamp duty", "transaction fee", "finra fee",
            "french transaction tax", "ptm levy", "charge amount",
        ]
        let costs = costTitles.flatMap { title in
            table.header.indices.filter { table.header[$0] == title || table.header[$0].dropLast(4) == title }
                .map { (value: $0, currency: table.column("currency " + title)) }
        }
        let conversion = (
            from: table.column("currency conversion from amount"), fromCurrency: table.column("currency currency conversion from amount"),
            to: table.column("currency conversion to amount"), toCurrency: table.column("currency currency conversion to amount")
        )
        var halves: [SplitHalf] = []

        for row in table.rows {
            let kind = row[action].lowercased()
            guard !kind.isEmpty, let when = StatementDate.parse(row[time]) else {
                statement.skip(row.number, row[action], "No date")
                continue
            }
            let units = LooseNumber.parse(row[shares])?.magnitudeValue ?? 0
            let quoted = Currency.normalize(row[priceCurrency])
            let isQuoted = quoted.code.count == 3 && quoted.code.allSatisfy(\.isLetter)
            let headerCurrency = total.flatMap { table.header[$0].split(separator: " ").last.map { $0.uppercased() } }
            let accountCurrency = row[totalCurrency].isEmpty
                ? headerCurrency.flatMap { Currency.isFiat($0) ? $0 : nil } : row[totalCurrency].uppercased()
            let value = LooseNumber.parse(row[total]) ?? 0

            var entry = ParsedStatement.Entry(kind: .buy, date: when.date, hasTime: when.hasTime)
            entry.row = row.number
            entry.currency = accountCurrency
            entry.externalID = Self.reference(row[identifier])
            if !row[ticker].isEmpty || !row[isin].isEmpty {
                entry.instrument = .init(
                    assetClass: Parsing.assetClass(fromName: row[name]), symbol: row[ticker], name: row[name],
                    isin: row[isin].isEmpty ? nil : row[isin], currency: isQuoted ? quoted.code : nil)
            }

            if kind.hasSuffix("buy") || kind.hasSuffix("sell") {
                let isBuy = kind.hasSuffix("buy")
                let fees = costs.reduce(Decimal(0)) { sum, cost in
                    let sameCurrency = cost.currency.map { row[$0].uppercased() == accountCurrency || row[$0].isEmpty } ?? true
                    return sameCurrency ? sum + (LooseNumber.parse(row[cost.value])?.magnitudeValue ?? 0) : sum
                }
                entry.kind = isBuy ? .buy : .sell
                entry.quantity = units
                entry.price = LooseNumber.parse(row[price]).map { $0 * quoted.scale }
                entry.priceCurrency = quoted.code
                entry.fee = fees
                // "Total" is what left or reached the account, so fees are already in it.
                entry.amount = isBuy ? value.magnitudeValue - fees : value.magnitudeValue + fees
            } else if kind.hasPrefix("dividend") {
                entry.kind = .dividend
                entry.amount = value
                entry.quantity = 0
            } else if kind.contains("interest") {
                entry.kind = .interest
                entry.amount = value
            } else if kind == "deposit" || kind.contains("cashback") {
                entry.kind = .deposit
                entry.amount = value.magnitudeValue
            } else if kind == "withdrawal" || kind.contains("card") {
                // Card refunds and credits are money coming back.
                entry.kind = kind.contains("card") && value > 0 ? .deposit : .withdrawal
                entry.amount = value.magnitudeValue
                entry.note = kind == "withdrawal" ? "" : row[action]
            } else if kind == "currency conversion" {
                // The total of a conversion is what it cost, on top of the amounts.
                guard addConversion(row, conversion, date: when, to: &statement), value != 0 else { continue }
                entry.kind = .fee
                entry.amount = value.magnitudeValue
                entry.note = row[action]
            } else if kind == "stock split close" || kind == "stock split open" {
                entry.quantity = units
                entry.amount = value.magnitudeValue
                halves.append(SplitHalf(entry: entry, isNew: kind.hasSuffix("open")))
                continue
            } else if kind == "stock split" {
                // The older single row holds the shares that were added.
                entry.kind = .split
                entry.quantity = LooseNumber.parse(row[shares]) ?? 0
            } else if kind.contains("stock distribution") || kind == "spin off" || kind == "transfer in" || kind == "transfer out" {
                guard units > 0 else { continue }
                entry.kind = kind == "transfer out" ? .transferOut : .transferIn
                entry.quantity = units
                entry.amount = kind.hasPrefix("transfer") ? value.magnitudeValue : 0
            } else if kind == "result adjustment" {
                entry.kind = value < 0 ? .fee : .interest
                entry.amount = value.magnitudeValue
                entry.note = row[action]
            } else {
                statement.skip(row.number, row[action], "Type not known")
                continue
            }
            if entry.note.isEmpty, entry.instrument == nil { entry.note = row[notes] }
            statement.entries.append(entry)
        }
        addSplits(halves, to: &statement)
        statement.currency = statement.entries.lazy.compactMap(\.currency).first
        return statement
    }

    /// A split comes as two rows: the position before it ("close") and after it ("open"), in either order.
    private struct SplitHalf {
        var entry: ParsedStatement.Entry
        var isNew: Bool

        func belongs(to other: SplitHalf) -> Bool {
            let (a, b) = (entry.instrument, other.entry.instrument)
            return abs(entry.date.timeIntervalSince(other.entry.date)) <= 60 && (a?.isin != nil && a?.isin == b?.isin || a?.symbol == b?.symbol)
        }
    }

    private func addSplits(_ halves: [SplitHalf], to statement: inout ParsedStatement) {
        var old = halves.filter { !$0.isNew }
        for new in halves where new.isNew {
            guard let index = old.firstIndex(where: { $0.belongs(to: new) }) else {
                // The other row is in the export of an earlier or later period.
                statement.skip(new.entry.row, "\(new.entry.instrument?.name ?? "") stock split", "Only one half of the split is in this file")
                continue
            }
            var (before, after) = (old.remove(at: index).entry, new.entry)
            if before.instrument?.isin == after.instrument?.isin {
                after.kind = .split
                after.quantity -= before.quantity
                after.amount = nil
            } else {
                // The shares got a new number, so the old ones are swapped for them at the same value.
                before.kind = .sell
                after.amount = before.amount
                statement.entries.append(before)
            }
            statement.entries.append(after)
        }
        for half in old {
            statement.skip(half.entry.row, "\(half.entry.instrument?.name ?? "") stock split", "Only one half of the split is in this file")
        }
    }

    private func addConversion(
        _ row: Table.Row, _ columns: (from: Int?, fromCurrency: Int?, to: Int?, toCurrency: Int?),
        date: StatementDate.Value, to statement: inout ParsedStatement
    ) -> Bool {
        guard let out = LooseNumber.parse(row[columns.from]), let back = LooseNumber.parse(row[columns.to]),
            !row[columns.fromCurrency].isEmpty, !row[columns.toCurrency].isEmpty
        else {
            statement.skip(row.number, "Currency conversion", "Amounts missing")
            return false
        }
        for (kind, amount, currency) in [
            (Transaction.Kind.withdrawal, out, row[columns.fromCurrency]), (.deposit, back, row[columns.toCurrency]),
        ] {
            var entry = ParsedStatement.Entry(kind: kind, date: date.date, hasTime: date.hasTime)
            entry.amount = amount.magnitudeValue
            entry.currency = currency.uppercased()
            entry.note = "Currency conversion"
            entry.row = row.number
            statement.entries.append(entry)
        }
        return true
    }

    /// The CSV writes `EOF44501427897` where the PDF writes `44501427897`.
    static func reference(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let digits = text.drop { $0.isLetter }
        return digits.count >= 8 && digits.allSatisfy(\.isNumber) ? String(digits) : text
    }

    // MARK: PDF

    private func parsePDF(_ lines: [String]) -> ParsedStatement? {
        guard lines.contains(where: { $0.contains("Trading 212") }) else { return nil }
        var statement = ParsedStatement(source: .trading212)
        // The statement repeats its tables for the CFD account, which holds no investments.
        var isCFD = false

        for (index, line) in lines.enumerated() {
            if let match = line.firstMatch(
                of: /(\d{2}\.\d{2}\.\d{4}|\d{4}-\d{2}-\d{2}|\d{2}\/\d{2}\/\d{4}) \d{2}:\d{2} \(UTC\) \D+ (\d{2}\.\d{2}\.\d{4}|\d{4}-\d{2}-\d{2}|\d{2}\/\d{2}\/\d{4}) (\d{2}:\d{2}) \(UTC\)/) {
                statement.periodStart = StatementDate.parse(String(match.1), order: .dayFirst)?.date
                statement.periodEnd = StatementDate.parse("\(match.2) \(match.3)", order: .dayFirst)?.date
            }
            if line.contains(" - "), line.first?.isLetter ?? false { isCFD = line.hasPrefix("CFD") }
            if readOrder(line, row: index + 1, into: &statement) || readIncome(line, row: index + 1, into: &statement) { continue }

            // Free cash per currency: "EUR barmittel 0.04 0.04".
            if !isCFD, let match = line.wholeMatch(of: /([A-Z]{3}) \p{L}+ (-?[\d.,]+)(?: -?[\d.,]+)?/), Currency.isFiat(String(match.1)),
                let end = statement.periodEnd, let amount = LooseNumber.parse(String(match.2), mark: .point) {
                statement.balances.append(.init(date: end, amount: amount, currency: String(match.1)))
                continue
            }

            // An open position: ticker, ISIN, currency, quantity, average price, current price.
            if let match = line.firstMatch(
                of: #/^(\S+) ([A-Z]{2}[A-Z0-9]{9}\d) ([A-Z]{3}) ([\d.]+) ([\d.]+) ([\d.]+) -?[\d.]+ [\d.]+ [\d.]+ /#),
                let held = LooseNumber.parse(String(match.4), mark: .point) {
                let quoted = Currency.normalize(String(match.3))
                statement.closingPositions.append(
                    .init(
                        instrument: .init(symbol: String(match.1), isin: String(match.2), currency: quoted.code),
                        quantity: held, averageCost: LooseNumber.parse(String(match.5), mark: .point).map { $0 * quoted.scale }))
            }
        }
        return statement.entries.isEmpty && statement.closingPositions.isEmpty ? nil : statement
    }

    /// Time, ticker, ISIN, currency, order number, direction, quantity, price and value. The words between
    /// differ per language, so the direction is matched against the languages the statement comes in.
    private func readOrder(_ line: String, row: Int, into statement: inout ParsedStatement) -> Bool {
        guard let match = line.firstMatch(
            of: /^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) (\S+) ([A-Z]{2}[A-Z0-9]{9}\d) ([A-Z]{3}) (\d+) (\p{L}+) ([\d.]+) ([\d.]+) ([\d.]+) (.*)$/),
            let when = StatementDate.parse(String(match.1)),
            let kind = TradeWords.direction(String(match.6)),
            let units = LooseNumber.parse(String(match.7), mark: .point),
            let price = LooseNumber.parse(String(match.8), mark: .point),
            let value = LooseNumber.parse(String(match.9), mark: .point)
        else { return false }

        let quoted = Currency.normalize(String(match.4))
        var entry = ParsedStatement.Entry(kind: kind, date: when.date, hasTime: true)
        entry.row = row
        entry.instrument = .init(symbol: String(match.2), isin: String(match.3), currency: quoted.code)
        entry.quantity = units
        entry.price = price * quoted.scale
        entry.priceCurrency = quoted.code
        entry.amount = value * quoted.scale
        entry.currency = quoted.code
        entry.externalID = String(match.5)
        // Exchange rate, account currency, conversion fee, other fees, result, value and in some countries tax,
        // which is negative when it was taken and positive when it was given back.
        if let tail = match.10.firstMatch(of: /([\d.]+) ([A-Z]{3}) (\S+) (\S+) \S+ ([\d.]+)(?: (\S+))?$/),
            let paid = LooseNumber.parse(String(tail.5), mark: .point) {
            entry.fee = [tail.3, tail.4].reduce(0) { $0 + (LooseNumber.parse(String($1), mark: .point)?.magnitudeValue ?? 0) }
            entry.amount = paid
            entry.tax = -(tail.6.flatMap { LooseNumber.parse(String($0), mark: .point) } ?? 0)
            entry.currency = String(tail.2)
        }
        statement.entries.append(entry)
        return true
    }

    /// Interest on cash, gross and with the tax taken from it, and dividends.
    private func readIncome(_ line: String, row: Int, into statement: inout ParsedStatement) -> Bool {
        func number(_ text: Substring?) -> Decimal { text.flatMap { LooseNumber.parse(String($0), mark: .point) } ?? 0 }

        // Time, kind, currency, amount and, where tax applies, the tax twice and the net amount.
        if let match = line.wholeMatch(of: /(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) (.+) ([A-Z]{3}) (-?[\d.,]+)(?: (\S+) \S+ -?[\d.,]+| \S+)/) {
            guard HeaderText.fold(String(match.2)).contains(/zins|interest|interet|interes|rente|odsetki|urok|dobanda|juros/),
                let when = StatementDate.parse(String(match.1)), number(match.4) != 0
            else { return true }
            var entry = ParsedStatement.Entry(kind: .interest, date: when.date, hasTime: true)
            entry.row = row
            entry.amount = number(match.4)
            entry.tax = -number(match.5)
            entry.currency = String(match.3)
            entry.note = String(match.2)
            statement.entries.append(entry)
            return true
        }
        // Ticker, ISIN, currency, country, shares, day of payment, per share, gross, tax rate, tax, exchange rate, currency, net.
        if let match = line.wholeMatch(
            of: /(\S+) ([A-Z]{2}[A-Z0-9]{9}\d) ([A-Z]{3}) .+ [\d.,]+ (\d{4}-\d{2}-\d{2}|\d{2}\.\d{2}\.\d{4})(?: [\d:]+)? [\d.,]+ [\d.,]+ \S+ \S+ [\d.,]+ ([A-Z]{3}) ([\d.,]+)/),
            let when = StatementDate.parse(String(match.4), order: .dayFirst) {
            var entry = ParsedStatement.Entry(kind: .dividend, date: when.date, hasTime: when.hasTime)
            entry.row = row
            entry.instrument = .init(symbol: String(match.1), isin: String(match.2), currency: Currency.normalize(String(match.3)).code)
            entry.amount = number(match.6)
            entry.currency = String(match.5)
            statement.entries.append(entry)
            return true
        }
        return false
    }
}

/// Words for buying and selling in the languages statements come in.
enum TradeWords {
    private static let buy: Set<String> = [
        "buy", "bought", "b", "kauf", "kaufen", "gekauft", "achat", "acheter", "compra", "comprar", "acquisto", "acquista",
        "koop", "gekocht", "nakup", "koupit", "kupno", "kup", "zakup", "vasarlas", "cumparare", "kop", "kob",
        "purchase", "nakoupeno",
    ]
    private static let sell: Set<String> = [
        "sell", "sold", "s", "verkauf", "verkaufen", "verkauft", "vente", "vendre", "venta", "vender", "venda", "vendita",
        "vendi", "verkoop", "verkocht", "prodej", "prodat", "sprzedaz", "sprzedaj", "eladas", "vanzare", "salj", "salg", "sale",
        "prodano",
    ]

    static func direction(_ word: String) -> Transaction.Kind? {
        let folded = HeaderText.fold(word)
        if buy.contains(folded) { return .buy }
        if sell.contains(folded) { return .sell }
        return nil
    }
}
