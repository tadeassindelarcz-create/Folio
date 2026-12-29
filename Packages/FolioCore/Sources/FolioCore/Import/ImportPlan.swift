import Foundation

/// What an import would add, worked out before anything is changed so that it can be reviewed.
public struct ImportPlan: Sendable {
    public struct Row: Identifiable, Sendable {
        public var transaction: Transaction
        /// Already in the account, so it is left out unless the user says otherwise.
        public var isDuplicate: Bool
        public var isIncluded: Bool

        public var id: UUID { transaction.id }
    }

    /// Units the statement lists at its end that its transactions do not explain.
    public struct Gap: Identifiable, Sendable {
        public var instrumentID: UUID
        public var listed: Decimal
        public var calculated: Decimal
        /// Average price paid, when the statement gives it.
        public var averageCost: Decimal?
        public var isIncluded: Bool

        public var id: UUID { instrumentID }
        public var missing: Decimal { listed - calculated }
    }

    public var source: StatementSource
    public var fileName: String
    public var account: Account
    public var isNewAccount: Bool
    /// Every instrument the statement mentions, matched with known ones where possible.
    public var instruments: [Instrument]
    public var rows: [Row]
    public var balances: [BalanceEntry]
    /// How many balances were known already.
    public var knownBalances: Int
    public var gaps: [Gap]
    public var skipped: [ParsedStatement.Skipped]
    private var openingDate: Date

    public var newTransactionCount: Int { rows.count { $0.isIncluded } + gaps.count { $0.isIncluded && $0.missing > 0 } }
    public var duplicateCount: Int { rows.count { $0.isDuplicate } }
    public var hasChanges: Bool { newTransactionCount > 0 || !balances.isEmpty }

    /// - Parameters:
    ///   - account: where to put everything, or nil for a new account.
    ///   - currency: the currency for amounts that the statement leaves open.
    public init(
        statement: ParsedStatement, fileName: String, library: Library, account chosen: Account?, currency: String, now: Date = Date()
    ) {
        source = statement.source
        self.fileName = fileName
        skipped = statement.skipped
        let mainCurrency = statement.currency ?? Self.usualCurrency(statement) ?? currency
        let target = chosen ?? Account(
            name: Self.freeName(statement.accountName, in: library), kind: statement.accountKind,
            institution: statement.source.institution, currency: mainCurrency, cashPolicy: statement.cashPolicy)
        isNewAccount = chosen == nil
        account = target
        // A statement that lists every payment can keep track of the cash from now on.
        if statement.cashPolicy == .followsTransactions, !library.balances.contains(where: { $0.accountID == target.id }) {
            account.cashPolicy = .followsTransactions
        }

        var matcher = InstrumentMatcher(library: library)
        var transactions: [(transaction: Transaction, hasTime: Bool)] = []
        for entry in statement.entries where entry.date <= now.addingTimeInterval(86_400) {
            let code = entry.currency ?? mainCurrency
            transactions.append((
                Transaction(
                    accountID: target.id, instrumentID: entry.instrument.map { matcher.match($0, tradedIn: entry.priceCurrency ?? code) },
                    kind: entry.kind, date: entry.date, quantity: entry.quantity, price: entry.price,
                    priceCurrency: entry.priceCurrency, amount: entry.amount, fee: entry.fee, tax: entry.tax, currency: code,
                    note: entry.note, externalID: entry.externalID),
                entry.hasTime
            ))
        }
        let known = library.transactions.filter { $0.accountID == target.id }
        let duplicates = DuplicateFinder.duplicates(of: transactions, in: known)
        rows = transactions.map { item in
            let isDuplicate = duplicates.contains(item.transaction.id)
            return Row(transaction: item.transaction, isDuplicate: isDuplicate, isIncluded: !isDuplicate)
        }

        let knownBalances = Set(library.balances.filter { $0.accountID == target.id }.map(BalanceKey.init))
        let entries = statement.balances.map {
            BalanceEntry(accountID: target.id, date: $0.date, amount: $0.amount, currency: $0.currency ?? mainCurrency, pocket: $0.pocket)
        }
        balances = entries.filter { !knownBalances.contains(BalanceKey($0)) }
        self.knownBalances = entries.count - balances.count

        openingDate = (statement.periodStart ?? statement.entries.first?.date ?? now).addingTimeInterval(-1)
        gaps = Self.gaps(statement, rows: rows, known: known, matcher: &matcher, now: now)
        instruments = matcher.used
    }

    /// Adds everything that is included and returns the record that can undo it.
    @discardableResult
    public func apply(to library: inout Library, now: Date = Date()) -> ImportRecord {
        let id = UUID()
        library.upsert(account)
        for instrument in instruments { library.upsert(instrument) }

        var added = rows.filter(\.isIncluded).map(\.transaction)
        for gap in gaps where gap.isIncluded && gap.missing > 0 {
            guard let instrument = instruments.first(where: { $0.id == gap.instrumentID }) else { continue }
            added.append(
                Transaction(
                    accountID: account.id, instrumentID: instrument.id, kind: .transferIn, date: openingDate, quantity: gap.missing,
                    price: gap.averageCost, priceCurrency: gap.averageCost == nil ? nil : instrument.currency,
                    amount: gap.averageCost.map { ($0 * gap.missing).rounded(2) }, currency: instrument.currency,
                    note: "Held before the statement began"))
        }
        for index in added.indices { added[index].importID = id }
        library.transactions += added
        library.balances += balances.map { balance in
            var copy = balance
            copy.importID = id
            return copy
        }
        let record = ImportRecord(
            id: id, date: now, fileName: fileName, source: source.title, accountID: account.id, createdAccount: isNewAccount,
            transactionCount: added.count, balanceCount: balances.count)
        library.imports.append(record)
        library.pruneInstruments()
        return record
    }

    /// The account that a statement most likely belongs to, or nil when it looks like a new one.
    public static func suggestedAccount(for statement: ParsedStatement, in library: Library) -> Account? {
        guard statement.source != .custom else { return nil }
        let used = Set(library.imports.filter { $0.source == statement.source.title }.map(\.accountID))
        var candidates = library.accounts.filter { used.contains($0.id) }
        // Revolut keeps shares and flexible funds apart, so its accounts are only matched by earlier imports.
        if candidates.isEmpty, statement.source.institution != "Revolut" {
            candidates = library.accounts.filter {
                $0.institution == statement.source.institution && $0.kind == statement.accountKind
            }
        }
        guard candidates.count > 1 else { return candidates.first }
        // With two accounts at one broker, the one that already has some of these rows is the right one.
        let overlaps = candidates.map { account in
            (account, ImportPlan(statement: statement, fileName: "", library: library, account: account, currency: account.currency).duplicateCount)
        }
        return overlaps.max { $0.1 < $1.1 }.flatMap { $0.1 > 0 ? $0.0 : nil }
    }

    // MARK: Details

    private struct BalanceKey: Hashable {
        var day: Day
        var currency: String
        var pocket: String
        var amount: Decimal

        init(_ entry: BalanceEntry) {
            day = Day(entry.date)
            currency = entry.currency
            pocket = entry.pocket
            amount = entry.amount
        }
    }

    private static func usualCurrency(_ statement: ParsedStatement) -> String? {
        let codes = statement.entries.compactMap(\.currency) + statement.balances.compactMap(\.currency)
        let counts = Dictionary(grouping: codes.filter(Currency.isFiat), by: { $0 }).mapValues(\.count)
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    private static func freeName(_ name: String, in library: Library) -> String {
        let taken = Set(library.accounts.map(\.name))
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) }!
    }

    /// Compares what the statement lists at its end with what the transactions add up to.
    private static func gaps(
        _ statement: ParsedStatement, rows: [Row], known: [Transaction], matcher: inout InstrumentMatcher, now: Date
    ) -> [Gap] {
        guard !statement.closingPositions.isEmpty else { return [] }
        let end = statement.periodEnd ?? now
        let relevant = (known + rows.filter(\.isIncluded).map(\.transaction)).filter { $0.date <= end }.sorted { $0.date < $1.date }
        var held: [UUID: Decimal] = [:]
        for transaction in relevant {
            guard let id = transaction.instrumentID else { continue }
            switch transaction.kind {
            case .buy, .reward, .transferIn: held[id, default: 0] += transaction.quantity
            // Going below zero is what a missing start looks like, so it must show.
            case .sell, .transferOut: held[id, default: 0] -= transaction.quantity
            case .split: held[id] = transaction.splitRatio.map { (held[id] ?? 0) * $0 } ?? (held[id] ?? 0) + transaction.quantity
            default: break
            }
        }
        return statement.closingPositions.compactMap { position in
            let id = matcher.match(position.instrument, tradedIn: position.instrument.currency ?? "EUR")
            let calculated = held[id] ?? 0
            let difference = position.quantity - calculated
            guard difference.magnitudeValue > max(position.quantity / 10_000, Decimal(sign: .plus, exponent: -8, significand: 1)) else { return nil }
            return Gap(
                instrumentID: id, listed: position.quantity, calculated: calculated, averageCost: position.averageCost,
                isIncluded: difference > 0)
        }
    }
}

/// Connects what statements call an instrument with the ones already in the library.
struct InstrumentMatcher {
    private var instruments: [Instrument]
    private var usedIDs: [UUID] = []

    init(library: Library) { instruments = library.instruments }

    var used: [Instrument] { usedIDs.compactMap { id in instruments.first { $0.id == id } } }

    mutating func match(_ ref: ParsedStatement.InstrumentRef, tradedIn currency: String) -> UUID {
        let index = find(ref) ?? add(ref, currency)
        complete(index, with: ref)
        let id = instruments[index].id
        if !usedIDs.contains(id) { usedIDs.append(id) }
        return id
    }

    private func find(_ ref: ParsedStatement.InstrumentRef) -> Int? {
        if ref.assetClass == .crypto {
            return instruments.firstIndex { $0.assetClass == .crypto && $0.symbol.caseInsensitiveCompare(ref.symbol) == .orderedSame }
        }
        let others = instruments.indices.filter { instruments[$0].assetClass != .crypto }
        if let isin = ref.isin {
            // The same share can be held in two currencies. The one that fits best comes first.
            let matches = others.filter { instruments[$0].isin == isin }
            if let match = matches.first(where: { instruments[$0].currency == ref.currency }) ?? matches.first { return match }
        }
        guard !ref.symbol.isEmpty else {
            guard ref.isin == nil, !ref.name.isEmpty else { return nil }
            return others.first { instruments[$0].name.caseInsensitiveCompare(ref.name) == .orderedSame }
        }
        return others.first { index in
            let known = instruments[index]
            guard known.symbol.caseInsensitiveCompare(ref.symbol) == .orderedSame else { return false }
            if let a = known.isin, let b = ref.isin, a != b { return false }
            return ref.currency == nil || known.currency == ref.currency
        }
    }

    private mutating func add(_ ref: ParsedStatement.InstrumentRef, _ currency: String) -> Int {
        if ref.assetClass == .crypto {
            let symbol = ref.symbol.uppercased()
            instruments.append(
                Instrument(
                    assetClass: .crypto, symbol: symbol, name: CryptoDirectory.coin(symbol)?.name ?? symbol, currency: "USD",
                    quoteSymbol: CryptoDirectory.quoteSymbol(for: symbol)))
        } else {
            instruments.append(
                Instrument(
                    assetClass: ref.assetClass ?? .stock, symbol: ref.symbol,
                    name: [ref.name, ref.symbol, ref.isin ?? ""].first { !$0.isEmpty } ?? "", isin: ref.isin,
                    currency: ref.currency ?? currency, quoteSymbol: Self.quoteSymbol(ref)))
        }
        return instruments.count - 1
    }

    /// "BRK.B" in New York is "BRK-B" to the price feed, and "SPYL" on Xetra is "SPYL.DE".
    private static func quoteSymbol(_ ref: ParsedStatement.InstrumentRef) -> String? {
        guard let suffix = ref.exchangeSuffix, !ref.symbol.isEmpty else { return nil }
        return ref.symbol.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: ".", with: "-") + suffix
    }

    /// Later statements often know more: an ISIN, a proper name or the exchange.
    private mutating func complete(_ index: Int, with ref: ParsedStatement.InstrumentRef) {
        guard instruments[index].assetClass != .crypto else { return }
        if instruments[index].isin == nil { instruments[index].isin = ref.isin }
        if instruments[index].symbol.isEmpty { instruments[index].symbol = ref.symbol }
        if !instruments[index].hasProperName, let name = [ref.name, ref.symbol].first(where: { !$0.isEmpty }) { instruments[index].name = name }
        if instruments[index].assetClass == .stock, let better = ref.assetClass { instruments[index].assetClass = better }
        if instruments[index].quoteSymbol == nil, !instruments[index].isPricedByHand {
            instruments[index].quoteSymbol = Self.quoteSymbol(ref)
        }
    }
}

/// Recognises rows that were imported before, or that overlap between two statements.
enum DuplicateFinder {
    static func duplicates(of new: [(transaction: Transaction, hasTime: Bool)], in known: [Transaction]) -> Set<UUID> {
        var open = Dictionary(grouping: known, by: Key.init)
        var references = Dictionary(grouping: known.filter { $0.externalID != nil }, by: { $0.externalID! })
        var result: Set<UUID> = []

        for (transaction, hasTime) in new {
            if let reference = transaction.externalID, let index = references[reference]?.firstIndex(where: { $0.kind == transaction.kind }) {
                let match = references[reference]!.remove(at: index)
                open[Key(match)]?.removeAll { $0.id == match.id }
                result.insert(transaction.id)
                continue
            }
            // Each known row can explain one new row, so two equal trades on one day both survive.
            guard let index = open[Key(transaction)]?.firstIndex(where: { same($0, transaction, hasTime: hasTime) }) else { continue }
            open[Key(transaction)]!.remove(at: index)
            result.insert(transaction.id)
        }
        return result
    }

    private struct Key: Hashable {
        var kind: Transaction.Kind
        var instrument: UUID?
        var size: Decimal

        init(_ transaction: Transaction) {
            kind = transaction.kind
            instrument = transaction.instrumentID
            // Statements for one account can round differently, so eight decimals are compared.
            size = (transaction.quantity != 0 ? transaction.quantity : transaction.amount ?? 0).rounded(8)
        }
    }

    private static func same(_ a: Transaction, _ b: Transaction, hasTime: Bool) -> Bool {
        if let first = a.externalID, let second = b.externalID, first != second { return false }
        if a.quantity == 0, a.currency != b.currency { return false }
        if abs(a.date.timeIntervalSince(b.date)) <= 60 { return true }
        // Midday marks a date without a time.
        let isTimeUnknown = !hasTime || a.date == Day(a.date).noon
        return isTimeUnknown && Day(a.date) == Day(b.date)
    }
}
