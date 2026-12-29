import Foundation

/// XTB's cash operations export, as CSV or as the "Cash operations" sheet of the Excel report.
struct XTBParser: StatementParser {
    func parse(_ document: StatementDocument) throws -> ParsedStatement? {
        guard document.format != .pdf else { return nil }
        for sheet in document.sheets {
            guard let table = Table.find(
                in: sheet, required: [["type"], ["time"], ["comment"], ["amount"], ["id"], ["symbol", "ticker", "instrument"]])
            else { continue }
            var statement = read(table)
            statement.currency = currency(in: document)
            return statement
        }
        return nil
    }

    private func read(_ table: Table) -> ParsedStatement {
        var statement = ParsedStatement(source: .xtb, cashPolicy: .followsTransactions)
        let type = table.column("type")
        let time = table.column("time")
        let comment = table.column("comment")
        let symbol = table.column("ticker", "symbol", "instrument")
        let name = table.column("ticker") == nil ? nil : table.column("instrument")
        let amount = table.column("amount")
        let identifier = table.column("id")
        let mark = LooseNumber.detectMark(in: table.samples([amount]))

        for row in table.rows {
            let kind = HeaderText.fold(row[type])
            if kind.isEmpty || kind == "total" { continue }
            guard let when = StatementDate.parse(row[time], order: .dayFirst), let value = LooseNumber.parse(row[amount], mark: mark)
            else {
                statement.skip(row.number, row[type], "Incomplete row")
                continue
            }
            var entry = ParsedStatement.Entry(kind: .deposit, date: when.date, hasTime: when.hasTime)
            entry.row = row.number
            entry.externalID = row[identifier].isEmpty ? nil : row[identifier]
            entry.amount = value.magnitudeValue
            entry.instrument = Self.instrument(row[symbol], name: row[name])

            // The number of units and the price are only in the comment: "OPEN BUY 34/42.5658 @ 11.7480".
            // It stays in English when the rest of the file is translated.
            let trade = row[comment].firstMatch(of: /(OPEN|CLOSE) BUY ([\d.]+)(?:\/[\d.]+)? @ ([\d.]+)/)

            switch kind {
            case "swap", "rollover", "close trade",
                _ where kind.hasPrefix("profit loss"):
                // Contracts for difference are not holdings, but their result changes the cash.
                entry.kind = value < 0 ? .fee : .interest
                entry.note = [row[symbol], row[comment]].filter { !$0.isEmpty }.joined(separator: ": ")
                entry.instrument = nil
            case _ where trade != nil || kind.contains("purchase") || kind.hasSuffix("sale") || kind.hasSuffix("sell"):
                guard let trade, let units = LooseNumber.parse(String(trade.2), mark: .point), units > 0, entry.instrument != nil
                else {
                    statement.skip(row.number, row[comment], "Trade without a quantity")
                    continue
                }
                entry.kind = trade.1 == "OPEN" ? .buy : .sell
                entry.quantity = units
                // London trades in pounds, pence, dollars and euros, and the file does not say which.
                if let currency = entry.instrument?.currency {
                    entry.price = LooseNumber.parse(String(trade.3), mark: .point)
                    entry.priceCurrency = currency
                }
            case _ where kind.hasPrefix("divid"):  // The export has long misspelled it "DIVIDENT".
                if let instrument = entry.instrument, instrument.exchangeSuffix == nil {
                    // An adjustment for a contract on an index, such as US30.cash.
                    entry.kind = value < 0 ? .fee : .interest
                    entry.note = instrument.symbol
                    entry.instrument = nil
                } else {
                    entry.kind = .dividend
                    entry.amount = value
                }
            case _ where kind.contains("spin off") || kind == "spinoff":
                entry.kind = .dividend
                entry.amount = value
                entry.note = row[comment]
            case _ where kind.contains("tax") || kind.contains("stamp duty"):
                entry.kind = .tax
                entry.amount = -value
            case _ where kind.contains("interest"):
                entry.kind = .interest
                entry.amount = value
            case _ where kind.contains("fee") || kind.contains("commission"):
                entry.kind = .fee
                entry.amount = -value
            case _ where kind.contains("deposit") || kind.contains("withdrawal") || kind.contains("transfer")
                || kind.contains("conversion") || kind.contains("correction"):
                entry.kind = value < 0 ? .withdrawal : .deposit
                entry.instrument = nil
                if kind.contains("transfer") { entry.note = row[comment] }
            default:
                statement.skip(row.number, row[type], "Type not known")
                continue
            }
            statement.entries.append(entry)
        }
        return statement
    }

    /// The Excel report has a "Currency" cell above the table. Newer files start with it: `EUR_123_2025.csv`.
    private func currency(in document: StatementDocument) -> String? {
        if let code = document.fileName.firstMatch(of: /(?:^|[_ -])([A-Z]{3})[_ -]\d/).map({ String($0.1) }), Currency.isFiat(code) {
            return code
        }
        for sheet in document.sheets {
            for (index, row) in sheet.rows.prefix(20).enumerated() {
                guard let column = row.firstIndex(where: { HeaderText.fold($0) == "currency" }) else { continue }
                let below = sheet.rows.indices.contains(index + 1) ? sheet.rows[index + 1] : []
                let right = row.dropFirst(column + 1).first { !$0.isEmpty }
                let candidates = [below.indices.contains(column) ? below[column] : "", right ?? ""]
                if let code = candidates.map({ $0.trimmingCharacters(in: .whitespaces).uppercased() }).first(where: Currency.isFiat) {
                    return code
                }
            }
        }
        return nil
    }

    /// "SPYL.DE" is ticker SPYL on Xetra. American shares end in ".US".
    static func instrument(_ text: String, name: String) -> ParsedStatement.InstrumentRef? {
        guard !text.isEmpty else { return nil }
        let parts = text.split(separator: ".")
        guard parts.count >= 2, let market = parts.last.map(String.init), let known = markets[market] else {
            return .init(symbol: text, name: name)
        }
        return .init(
            assetClass: Parsing.assetClass(fromName: name), symbol: parts.dropLast().joined(separator: "."), name: name,
            currency: known.currency, exchangeSuffix: known.suffix)
    }

    private static let markets: [String: (suffix: String, currency: String?)] = [
        "US": ("", "USD"), "DE": (".DE", "EUR"), "UK": (".L", nil), "FR": (".PA", "EUR"), "NL": (".AS", "EUR"),
        "IT": (".MI", "EUR"), "ES": (".MC", "EUR"), "PL": (".WA", "PLN"), "CZ": (".PR", "CZK"), "BE": (".BR", "EUR"),
        "PT": (".LS", "EUR"), "CH": (".SW", "CHF"), "SE": (".ST", "SEK"), "DK": (".CO", "DKK"), "NO": (".OL", "NOK"),
        "FI": (".HE", "EUR"),
    ]
}
