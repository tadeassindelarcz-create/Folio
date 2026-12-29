import Foundation

public enum CostMethod: String, Codable, CaseIterable, Sendable {
    case average, firstIn

    public var title: String {
        switch self {
        case .average: "Average cost"
        case .firstIn: "First in, first out"
        }
    }
}

/// What is left of one instrument after all its transactions, and what it has earned.
/// Money is in the main currency unless a name says otherwise.
public struct Position: Identifiable, Sendable {
    public struct Share: Hashable, Sendable {
        public var quantity: Decimal
        public var cost: Double
    }

    public struct TradePrice: Hashable, Sendable {
        public var value: Double
        public var currency: String
        public var date: Date
    }

    public var instrumentID: UUID
    public var quantity: Decimal = 0
    /// What was paid for the units still held, fees included.
    public var cost: Double = 0
    public var accounts: [UUID: Share] = [:]
    /// Average price paid per unit, without fees, in the instrument's own currency.
    public var averagePrice: Double?
    public var realizedGain: Double = 0
    /// Dividends after tax.
    public var income: Double = 0
    public var fees: Double = 0
    /// Units that were sold but never bought, which means that history is missing.
    public var missingUnits: Decimal = 0
    /// True when some units arrived without a price and their cost had to be estimated.
    public var isCostEstimated = false
    /// False when an exchange rate was missing.
    public var isCostKnown = true
    public var firstDate: Date?
    public var lastDate: Date?
    public var lastTrade: TradePrice?

    public var id: UUID { instrumentID }

    init(instrumentID: UUID) { self.instrumentID = instrumentID }
}

/// Works out positions from transactions.
public struct PositionLedger: Sendable {
    /// The state of an instrument at the end of a day on which something happened.
    struct Step: Sendable {
        var day: Day
        var quantity: Double
        var cost: Double
        /// Profit from sales and income so far, less fees.
        var earned: Double
        var tradePrice: Position.TradePrice?
    }

    public private(set) var positions: [UUID: Position] = [:]
    var steps: [UUID: [Step]] = [:]

    public init(library: Library, converter: Converter, baseCurrency: String, method: CostMethod = .average) {
        let instruments = Dictionary(library.instruments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(grouping: library.transactions.filter { $0.instrumentID != nil }) { $0.instrumentID! }
        for (id, transactions) in groups {
            guard let instrument = instruments[id] else { continue }
            var book = InstrumentBook(instrument: instrument, converter: converter, base: baseCurrency, method: method)
            book.run(transactions)
            positions[id] = book.position
            steps[id] = book.steps
        }
    }
}

/// The running state of one instrument.
private struct InstrumentBook {
    struct Lot {
        var quantity: Decimal
        var cost: Double
        /// Price paid without fees, in the instrument's currency.
        var paid: Double
        var isEstimated = false
    }

    let instrument: Instrument
    let converter: Converter
    let base: String
    let method: CostMethod
    var lots: [UUID: [Lot]] = [:]
    var position: Position
    var steps: [PositionLedger.Step] = []

    init(instrument: Instrument, converter: Converter, base: String, method: CostMethod) {
        self.instrument = instrument
        self.converter = converter
        self.base = base
        self.method = method
        position = Position(instrumentID: instrument.id)
    }

    mutating func run(_ transactions: [Transaction]) {
        let ordered = transactions.map(aligned).enumerated().sorted { a, b in
            if a.element.date != b.element.date { return a.element.date < b.element.date }
            if a.element.kind.processingRank != b.element.kind.processingRank {
                return a.element.kind.processingRank < b.element.kind.processingRank
            }
            return a.offset < b.offset
        }.map(\.element)

        let moves = TransferMatcher.pairs(in: ordered)
        let partner = Dictionary(uniqueKeysWithValues: moves.flatMap { [($0.out.id, $0), ($0.in.id, $0)] })
        var moved: Set<UUID> = []

        for transaction in ordered {
            if let move = partner[transaction.id] {
                // Whichever side comes first moves the units, so a clock that is off does no harm.
                if moved.insert(move.out.id).inserted { apply(move) }
            } else {
                apply(transaction)
            }
            note(transaction)
        }
        finish()
    }

    /// Brokers book a split days after it took effect. Prices change on the day itself, so units must too.
    private func aligned(_ transaction: Transaction) -> Transaction {
        guard transaction.kind == .split, let symbol = instrument.quoteSymbol,
            let splits = converter.prices.histories[symbol]?.splits
        else { return transaction }
        let booked = Day(transaction.date)
        guard let split = splits.min(by: { abs($0.day.distance(to: booked)) < abs($1.day.distance(to: booked)) }),
            abs(split.day.distance(to: booked)) <= 20
        else { return transaction }
        var copy = transaction
        copy.date = split.day.start
        return copy
    }

    private mutating func apply(_ transaction: Transaction) {
        let day = Day(transaction.date)
        let account = transaction.accountID
        switch transaction.kind {
        case .buy:
            let gross = transaction.grossAmount ?? 0
            let cost = value(gross + transaction.fee + transaction.tax, transaction.currency, day)
            lots[account, default: []].append(Lot(quantity: transaction.quantity, cost: cost, paid: paid(transaction, day)))
        case .reward:
            lots[account, default: []].append(Lot(quantity: transaction.quantity, cost: 0, paid: 0))
        case .transferIn:
            lots[account, default: []].append(arrival(transaction, day))
        case .sell:
            let removed = remove(transaction.quantity, from: account)
            let held = transaction.quantity == 0 ? 1 : 1 - (removed.missing / transaction.quantity).doubleValue
            let proceeds = value((transaction.grossAmount ?? 0) - transaction.fee - transaction.tax, transaction.currency, day)
            // Units with no known purchase would look like pure profit, so they are left out.
            position.realizedGain += proceeds * held - removed.cost
            position.missingUnits += removed.missing
        case .transferOut:
            position.missingUnits += remove(transaction.quantity, from: account).missing
        case .split:
            split(transaction, account)
        case .fee, .tax:
            if transaction.quantity > 0 {
                position.realizedGain -= remove(transaction.quantity, from: account).cost
            } else {
                let amount = value(transaction.grossAmount ?? 0, transaction.currency, day)
                if transaction.kind == .tax { position.income -= amount } else { position.fees += amount }
            }
        case .dividend, .interest:
            position.income += value((transaction.grossAmount ?? 0) - transaction.fee - transaction.tax, transaction.currency, day)
        case .deposit, .withdrawal:
            break
        }
    }

    private mutating func apply(_ move: TransferMatcher.Move) {
        let removed = remove(move.out.quantity, from: move.out.accountID)
        position.missingUnits += removed.missing
        var lot = Lot(quantity: move.in.quantity, cost: removed.cost, paid: removed.paid, isEstimated: removed.isEstimated)
        if removed.missing >= move.out.quantity { lot = arrival(move.in, Day(move.in.date)) }
        lots[move.in.accountID, default: []].append(lot)
    }

    /// Units from outside. Their cost is what the statement says they were worth, else the market price.
    private mutating func arrival(_ transaction: Transaction, _ day: Day) -> Lot {
        if let gross = transaction.grossAmount {
            return Lot(
                quantity: transaction.quantity, cost: value(gross + transaction.fee, transaction.currency, day),
                paid: paid(transaction, day), isEstimated: transaction.price == nil && gross != 0)
        }
        var price: Double?
        if let symbol = instrument.quoteSymbol { price = converter.prices.histories[symbol]?.close(onOrBefore: day) }
        let paid = (price ?? position.lastTrade?.value ?? 0) * transaction.quantity.doubleValue
        return Lot(
            quantity: transaction.quantity, cost: value(paid, instrument.currency, day), paid: paid, isEstimated: true)
    }

    private mutating func split(_ transaction: Transaction, _ account: UUID) {
        guard var held = lots[account] else { return }
        let before = held.reduce(Decimal(0)) { $0 + $1.quantity }
        guard before > 0 else { return }
        let after = transaction.splitRatio.map { before * $0 } ?? before + transaction.quantity
        guard after > 0 else {
            lots[account] = []
            return
        }
        for index in held.indices { held[index].quantity = (held[index].quantity * after / before).rounded(12) }
        // Rounding must not create or lose units.
        held[held.count - 1].quantity += after - held.reduce(Decimal(0)) { $0 + $1.quantity }
        lots[account] = held
    }

    private mutating func remove(
        _ quantity: Decimal, from account: UUID
    ) -> (cost: Double, paid: Double, missing: Decimal, isEstimated: Bool) {
        var held = lots[account] ?? []
        let total = held.reduce(Decimal(0)) { $0 + $1.quantity }
        let taken = min(quantity, total)
        // Statements round, so a sale can come out a hair larger than what was bought.
        let shortfall = quantity - taken
        let missing = shortfall <= quantity / 100_000 ? 0 : shortfall
        guard taken > 0 else { return (0, 0, missing, false) }

        var cost = 0.0
        var paid = 0.0
        let isEstimated = held.contains(where: \.isEstimated)
        if taken == total {
            cost = held.reduce(0) { $0 + $1.cost }
            paid = held.reduce(0) { $0 + $1.paid }
            held = []
        } else {
            switch method {
            case .average:
                let part = (taken / total).doubleValue
                let quantityLeft = total - taken
                cost = held.reduce(0) { $0 + $1.cost } * part
                paid = held.reduce(0) { $0 + $1.paid } * part
                let left = Lot(
                    quantity: quantityLeft, cost: held.reduce(0) { $0 + $1.cost } - cost,
                    paid: held.reduce(0) { $0 + $1.paid } - paid, isEstimated: isEstimated)
                held = [left]
            case .firstIn:
                var open = taken
                while open > 0, let first = held.first {
                    if first.quantity <= open {
                        cost += first.cost
                        paid += first.paid
                        open -= first.quantity
                        held.removeFirst()
                    } else {
                        let part = (open / first.quantity).doubleValue
                        cost += first.cost * part
                        paid += first.paid * part
                        held[0].quantity -= open
                        held[0].cost -= first.cost * part
                        held[0].paid -= first.paid * part
                        open = 0
                    }
                }
            }
        }
        lots[account] = held
        return (cost, paid, missing, isEstimated)
    }

    /// Converts to the main currency at the rate of that day.
    private mutating func value(_ amount: Decimal, _ currency: String, _ day: Day) -> Double {
        value(amount.doubleValue, currency, day)
    }

    private mutating func value(_ amount: Double, _ currency: String, _ day: Day) -> Double {
        guard amount != 0 else { return 0 }
        guard let rate = converter.rate(from: currency, to: base, on: day) else {
            position.isCostKnown = false
            return 0
        }
        return amount * rate
    }

    private func paid(_ transaction: Transaction, _ day: Day) -> Double {
        let code = transaction.priceCurrency ?? transaction.currency
        if let price = transaction.price, code == instrument.currency { return (price * transaction.quantity).doubleValue }
        let (amount, currency) = transaction.grossAmount.map { ($0, transaction.currency) }
            ?? (transaction.price.map { $0 * transaction.quantity } ?? 0, code)
        return amount.doubleValue * (converter.rate(from: currency, to: instrument.currency, on: day) ?? 0)
    }

    /// Records dates, the last trade price and the state at the end of the day.
    private mutating func note(_ transaction: Transaction) {
        if position.firstDate == nil { position.firstDate = transaction.date }
        position.lastDate = transaction.date
        if transaction.kind == .buy || transaction.kind == .sell, transaction.quantity > 0 {
            if let price = transaction.price, price > 0 {
                position.lastTrade = .init(
                    value: price.doubleValue, currency: transaction.priceCurrency ?? transaction.currency, date: transaction.date)
            } else if let amount = transaction.grossAmount, amount > 0 {
                position.lastTrade = .init(
                    value: (amount / transaction.quantity).doubleValue, currency: transaction.currency, date: transaction.date)
            }
        }
        let all = lots.values.joined()
        let step = PositionLedger.Step(
            day: Day(transaction.date), quantity: all.reduce(Decimal(0)) { $0 + $1.quantity }.doubleValue,
            cost: all.reduce(0) { $0 + $1.cost }, earned: position.realizedGain + position.income - position.fees,
            tradePrice: position.lastTrade)
        if steps.last?.day == step.day { steps[steps.count - 1] = step } else { steps.append(step) }
    }

    private mutating func finish() {
        for (account, held) in lots {
            let quantity = held.reduce(Decimal(0)) { $0 + $1.quantity }
            guard quantity != 0 else { continue }
            position.accounts[account] = .init(quantity: quantity, cost: held.reduce(0) { $0 + $1.cost })
        }
        let all = lots.values.joined()
        position.quantity = all.reduce(Decimal(0)) { $0 + $1.quantity }
        position.cost = all.reduce(0) { $0 + $1.cost }
        position.isCostEstimated = all.contains { $0.isEstimated && $0.quantity > 0 }
        if position.quantity > 0 {
            let paid = all.reduce(0) { $0 + $1.paid }
            position.averagePrice = paid > 0 ? paid / position.quantity.doubleValue : nil
        }
    }
}

/// Finds units that left one account and arrived in another, so that they keep what was paid for them.
enum TransferMatcher {
    struct Move {
        var out: Transaction
        var `in`: Transaction
    }

    static func pairs(in transactions: [Transaction]) -> [Move] {
        let arrivals = transactions.filter { $0.kind == .transferIn && $0.quantity > 0 }
        var departures = transactions.filter { $0.kind == .transferOut && $0.quantity > 0 }
        var moves: [Move] = []
        for arrival in arrivals {
            let match = departures.indices.filter { fits(departures[$0], arrival) }.min { a, b in
                gap(departures[a], arrival) < gap(departures[b], arrival)
            }
            guard let match else { continue }
            moves.append(Move(out: departures.remove(at: match), in: arrival))
        }
        return moves
    }

    private static func gap(_ out: Transaction, _ arrival: Transaction) -> TimeInterval {
        abs(arrival.date.timeIntervalSince(out.date))
    }

    private static func fits(_ out: Transaction, _ arrival: Transaction) -> Bool {
        guard out.accountID != arrival.accountID else { return false }
        let delay = arrival.date.timeIntervalSince(out.date)
        guard delay > -43_200, delay < 5 * 86_400 else { return false }
        // The network keeps a little of what is sent.
        let lost = out.quantity - arrival.quantity
        return lost >= -out.quantity / 1000 && lost <= max(out.quantity * 3 / 100, Decimal(sign: .plus, exponent: -4, significand: 5))
    }
}
