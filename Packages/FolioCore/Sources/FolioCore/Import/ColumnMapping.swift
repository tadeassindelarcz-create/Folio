import Foundation

/// Says which column holds what, for files that Folio does not know.
public struct ColumnMapping: Codable, Hashable, Sendable {
    public enum Field: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
        case date, time, kind, symbol, isin, name, quantity, price, amount, currency, fee, tax, reference, balance

        public var title: String {
            switch self {
            case .date: "Date"
            case .time: "Time"
            case .kind: "Type"
            case .symbol: "Ticker"
            case .isin: "ISIN"
            case .name: "Name"
            case .quantity: "Quantity"
            case .price: "Price per unit"
            case .amount: "Total amount"
            case .currency: "Currency"
            case .fee: "Fee"
            case .tax: "Tax"
            case .reference: "Reference"
            case .balance: "Balance"
            }
        }
    }

    public var headerRow: Int
    public var columns: [Field: Int]
    public var dayOrder: DayOrder?
    public var decimalMark: DecimalMark?
    public var assetClass: AssetClass

    public init(
        headerRow: Int, columns: [Field: Int], dayOrder: DayOrder? = nil, decimalMark: DecimalMark? = nil,
        assetClass: AssetClass = .stock
    ) {
        self.headerRow = headerRow
        self.columns = columns
        self.dayOrder = dayOrder
        self.decimalMark = decimalMark
        self.assetClass = assetClass
    }

    /// What is still missing before the file can be imported, or nil when it is ready.
    public var problem: String? {
        guard columns[.date] != nil else { return "Choose the column with the date." }
        if columns[.balance] != nil { return nil }
        guard columns[.symbol] != nil || columns[.isin] != nil || columns[.name] != nil else {
            return "Choose a column that names the investment: ticker, ISIN or name. For a bank account, choose the balance."
        }
        guard columns[.quantity] != nil else { return "Choose the column with the quantity." }
        guard columns[.price] != nil || columns[.amount] != nil else { return "Choose the price per unit or the total amount." }
        return nil
    }

    // MARK: Guessing

    /// Titles in the languages that European brokers and banks use, reduced by `HeaderText.fold`.
    private static let titles: [(field: Field, names: Set<String>)] = [
        (.date, ["date", "datum", "trade date", "tradedate", "transaction date", "booking date", "completed date", "date utc", "fecha",
            "data", "date de l operation", "date operation", "buchungstag", "buchungsdatum", "valuta", "valutadatum", "datum zauctovani",
            "datum provedeni", "data operacji", "data transakcji", "settlement date", "value date", "timestamp", "datetime", "date time", "created at", "executed at",
            "settledate", "handelsdatum", "boekdatum", "transaction time", "trade date time", "bokforingsdag"]),
        (.time, ["time", "uhrzeit", "cas", "tijd", "hora", "heure", "ora", "czas"]),
        (.kind, ["type", "typ", "action", "side", "transaction type", "buy sell", "direction", "operation", "art", "tipo", "akce",
            "aktion", "transaktionstyp", "activity type", "sens", "rodzaj", "b s", "transaction",
            "typ av transaktion", "transactietype", "type mutatie", "type de transaction", "tipo de operacion", "way"]),
        (.symbol, ["symbol", "ticker", "code", "asset", "coin", "instrument", "instrument code", "security symbol", "pair", "crypto", "symbole", "asset id", "base currency name"]),
        (.isin, ["isin", "isin code", "security id", "instrument isin", "identifier", "security isin"]),
        (.name, ["name", "product", "produkt", "security", "security name", "description", "company", "bezeichnung", "wertpapier", "nazev",
            "producto", "produit", "libelle", "popis", "nazwa", "title", "fund", "fond", "instrument name", "cenny papir", "omschrijving",
            "naam", "asset name", "holdingname", "vardepapper beskrivning", "denominacion", "wertpapierbezeichnung"]),
        (.quantity, ["quantity", "qty", "shares", "units", "no of shares", "number of shares", "amount of shares", "anzahl", "stuck", "pocet",
            "pocet kusu", "mnozstvi", "aantal", "cantidad", "quantite", "quantita", "ilosc", "liczba", "volume", "filled", "executed", "nominal", "anteile", "antal",
            "asset quantity", "base amount", "btc amount"]),
        (.price, ["price", "price per share", "price share", "unit price", "share price", "trade price", "tradeprice", "kurs", "cena", "cena za kus", "koers",
            "precio", "cours", "prezzo", "execution price", "average price", "avg price", "preis", "kurz", "nav", "price per unit",
            "asset price", "prix", "quote price", "btc price"]),
        (.amount, ["amount", "total", "total amount", "value", "net amount", "gross amount", "proceeds", "betrag", "gesamt", "wert", "castka", "objem",
            "celkem", "hodnota", "bedrag", "totaal", "importe", "montant", "importo", "kwota", "wartosc", "trademoney", "cost", "consideration", "net value",
            "belopp", "waarde", "transaction amount", "cash flow", "total trade value", "gesamtbetrag", "fiat amount", "quote amount"]),
        (.currency, ["currency", "ccy", "currencyprimary", "wahrung", "mena", "valuta", "munt", "moneda", "devise", "waluta", "trade currency", "price currency",
            "transaktionsvaluta", "transaction currency", "account currency", "valuta mutatie", "quote currency", "fiat currency"]),
        (.fee, ["fee", "fees", "commission", "gebuhr", "gebuhren", "poplatek", "poplatky", "provision", "kosten", "comision", "frais", "commissioni", "prowizja", "ibcommission", "charges", "brokerage", "courtage",
            "costs", "fees comm", "fee amount"]),
        (.tax, ["tax", "taxes", "withholding tax", "steuer", "steuern", "dan", "belasting", "impuesto", "impot", "tasse", "podatek"]),
        (.reference, ["id", "reference", "transaction id", "order id", "trade id", "txid", "reference number", "ordernummer", "order number"]),
        (.balance, ["balance", "saldo", "zustatek", "solde", "running balance", "account balance", "kontostand", "saldo po operacji", "balance after"]),
    ]

    static func field(forTitle title: String) -> Field? {
        let folded = HeaderText.fold(title)
        guard !folded.isEmpty else { return nil }
        return titles.first { $0.names.contains(folded) }?.field
    }

    /// Titles often say a little more than expected, such as "Price per share in EUR".
    private static func field(forLongTitle title: String) -> Field? {
        let folded = HeaderText.fold(title)
        guard !["rate", "fx", "currency", "valutakurs"].contains(where: folded.contains) else { return nil }
        let matches = titles.flatMap { entry in entry.names.filter { folded.hasPrefix($0 + " ") }.map { (entry.field, $0.count) } }
        return matches.max { $0.1 < $1.1 }?.0
    }

    /// Makes a first guess from the column titles and from what is in the cells.
    public static func guess(for sheet: Sheet) -> ColumnMapping {
        let candidates = sheet.rows.indices.prefix(40)
        let header = candidates.max { a, b in score(sheet.rows[a]) < score(sheet.rows[b]) } ?? 0
        var columns: [Field: Int] = [:]
        if sheet.rows.indices.contains(header) {
            for (index, title) in sheet.rows[header].enumerated() {
                if let field = field(forTitle: title), columns[field] == nil { columns[field] = index }
            }
            let taken = Set(columns.values)
            for (index, title) in sheet.rows[header].enumerated() where !taken.contains(index) {
                if let field = field(forLongTitle: title), columns[field] == nil { columns[field] = index }
            }
        }
        let body = sheet.rows.dropFirst(header + 1).prefix(200)
        func cells(_ column: Int) -> [String] { body.compactMap { $0.indices.contains(column) ? $0[column] : nil }.filter { !$0.isEmpty } }
        let width = body.map(\.count).max() ?? 0

        if columns[.date] == nil {
            columns[.date] = (0..<width).first { index in
                let values = cells(index)
                return !values.isEmpty && values.allSatisfy { StatementDate.parse($0) != nil }
            }
        }
        if columns[.isin] == nil {
            columns[.isin] = (0..<width).first { index in
                let values = cells(index)
                return !values.isEmpty && values.filter(Parsing.looksLikeISIN).count * 2 > values.count
            }
        }
        let numeric = [columns[.quantity], columns[.price], columns[.amount], columns[.balance]].compactMap { $0 }.flatMap(cells)
        let isCrypto = columns[.symbol].map { column in
            let values = cells(column)
            return !values.isEmpty && values.filter { CryptoDirectory.isKnown($0) }.count * 2 > values.count
        } ?? false
        return ColumnMapping(
            headerRow: header, columns: columns, dayOrder: columns[.date].flatMap { StatementDate.detectOrder(in: cells($0)) },
            decimalMark: LooseNumber.detectMark(in: numeric), assetClass: isCrypto ? .crypto : .stock)
    }

    private static func score(_ row: [String]) -> Int { Set(row.compactMap(field(forTitle:))).count }

    /// Identifies a layout, so that a mapping made once is found again for the next file.
    public static func signature(of sheet: Sheet, headerRow: Int) -> String {
        guard sheet.rows.indices.contains(headerRow) else { return "" }
        return sheet.rows[headerRow].map(HeaderText.fold).joined(separator: "|")
    }

    // MARK: Reading

    public func read(_ sheet: Sheet, assumedCurrency: String?) -> ParsedStatement {
        var statement = ParsedStatement(source: .custom, currency: assumedCurrency)
        guard sheet.rows.indices.contains(headerRow) else { return statement }
        let table = Table(sheet: sheet, headerRow: headerRow)
        let holdsInvestments = columns[.quantity] != nil
        statement.accountKind = !holdsInvestments ? .bank : assetClass == .crypto ? .crypto : .brokerage

        for row in table.rows {
            func text(_ field: Field) -> String { row[columns[field]] }
            func number(_ field: Field) -> Decimal? { LooseNumber.parse(text(field), mark: decimalMark) }
            func money(_ field: Field) -> LooseNumber.Money? { LooseNumber.parseMoney(text(field), mark: decimalMark) }

            let stamp = columns[.time] == columns[.date] ? text(.date) : "\(text(.date)) \(text(.time))"
            guard let when = StatementDate.parse(stamp, order: dayOrder) ?? StatementDate.parse(text(.date), order: dayOrder) else {
                if row.cells.contains(where: { !$0.isEmpty }) { statement.skip(row.number, row.cells.joined(separator: " "), "No date") }
                continue
            }
            let written = text(.currency).trimmingCharacters(in: .whitespaces)
            let code = written.isEmpty ? nil : Currency.normalize(written)
            let currency = code?.code ?? money(.amount)?.currency ?? money(.price)?.currency ?? money(.balance)?.currency
            let scale = code?.scale ?? 1

            if columns[.balance] != nil, let balance = number(.balance) {
                statement.balances.append(.init(date: when.date, amount: balance * scale, currency: currency))
            }
            guard holdsInvestments else { continue }

            var entry = ParsedStatement.Entry(kind: .buy, date: when.date, hasTime: when.hasTime)
            entry.row = row.number
            entry.currency = currency
            entry.price = number(.price).map { $0.magnitudeValue * scale }
            entry.priceCurrency = currency
            entry.amount = number(.amount).map { $0.magnitudeValue * scale }
            entry.fee = (number(.fee)?.magnitudeValue ?? 0) * scale
            entry.tax = (number(.tax)?.magnitudeValue ?? 0) * scale
            entry.externalID = text(.reference).isEmpty ? nil : text(.reference)
            let quantity = number(.quantity) ?? 0
            entry.quantity = quantity.magnitudeValue

            let symbol = text(.symbol)
            let isin = Parsing.looksLikeISIN(text(.isin)) ? text(.isin) : nil
            if !symbol.isEmpty || isin != nil || !text(.name).isEmpty {
                entry.instrument = .init(
                    assetClass: assetClass == .stock ? Parsing.assetClass(fromName: text(.name)) : assetClass, symbol: symbol,
                    name: text(.name), isin: isin, currency: currency)
            }

            let word = text(.kind)
            guard let kind = Self.kind(word, quantity: quantity, amount: number(.amount)) else {
                statement.skip(row.number, word, "Type not known")
                continue
            }
            entry.kind = kind
            if kind.movesUnits {
                guard entry.quantity > 0, entry.instrument != nil else {
                    statement.skip(row.number, row.cells.joined(separator: " "), "No quantity or name")
                    continue
                }
                if entry.amount == nil, let price = entry.price { entry.amount = price * entry.quantity }
            } else {
                entry.quantity = 0
                if kind == .deposit || kind == .withdrawal { entry.instrument = nil }
                guard entry.amount != nil else {
                    statement.skip(row.number, word, "No amount")
                    continue
                }
            }
            statement.entries.append(entry)
        }
        statement.entries.sort { $0.date < $1.date }
        statement.compactBalances()
        return statement
    }

    private static func kind(_ word: String, quantity: Decimal, amount: Decimal?) -> Transaction.Kind? {
        let folded = HeaderText.fold(word)
        // With no type column, or one that says something like "Market", the sign decides.
        let bySign: Transaction.Kind? = quantity == 0 ? nil : quantity < 0 ? .sell : .buy
        guard !folded.isEmpty else { return bySign }
        let words = folded.split(separator: " ").map(String.init)
        if let trade = words.lazy.compactMap(TradeWords.direction).first { return trade }
        func mentions(_ stems: String...) -> Bool { stems.contains(where: folded.contains) }
        if mentions("divid", "dywidend", "utdelning") { return mentions("tax", "steuer", "belasting") ? .tax : .dividend }
        if mentions("interest", "zins", "urok", "rente", "ranta", "interet", "odsetki") { return .interest }
        if mentions("reward", "staking", "airdrop") { return .reward }
        if mentions("deposit", "top up", "vklad", "einzahlung", "storting", "insattning", "versement", "wplata") {
            return quantity != 0 ? .transferIn : .deposit
        }
        if mentions("withdraw", "vyber", "auszahlung", "onttrekking", "uttag", "retrait", "prelievo", "wyplata") {
            return quantity != 0 ? .transferOut : .withdrawal
        }
        if mentions("receive", "transfer in") { return .transferIn }
        if mentions("send", "transfer out") { return .transferOut }
        if mentions("split") { return .split }
        if mentions("fee", "poplat", "gebuhr", "kosten") { return .fee }
        if mentions("tax", "steuer", "belasting") { return .tax }
        return bySign
    }
}

/// A mapping made by hand, kept for the next file with the same titles.
public struct SavedMapping: Codable, Hashable, Sendable {
    public var signature: String
    public var mapping: ColumnMapping

    public init(signature: String, mapping: ColumnMapping) {
        self.signature = signature
        self.mapping = mapping
    }
}
