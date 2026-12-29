import Foundation

/// Works out how much money each account holds.
public struct CashLedger: Sendable {
    public struct Key: Hashable, Sendable {
        public var accountID: UUID
        public var currency: String
        public var pocket: String
    }

    struct Step: Sendable {
        var day: Day
        var amount: Double
    }

    /// What is there now.
    public private(set) var amounts: [Key: Decimal] = [:]
    /// Accounts whose cash came out below zero, which means that part of the history is missing.
    public private(set) var incomplete: Set<UUID> = []
    var steps: [Key: [Step]] = [:]

    public init(library: Library) {
        let balances = Dictionary(grouping: library.balances, by: \.accountID)
        let transactions = Dictionary(grouping: library.transactions, by: \.accountID)
        for account in library.accounts {
            let known = balances[account.id] ?? []
            switch account.cashPolicy {
            case .enteredBalances: useBalances(known)
            case .followsTransactions: follow(transactions[account.id] ?? [], anchors: known, account: account.id)
            }
        }
    }

    private mutating func useBalances(_ entries: [BalanceEntry]) {
        let groups = Dictionary(grouping: entries) { Key(accountID: $0.accountID, currency: $0.currency, pocket: $0.pocket) }
        for (key, group) in groups {
            let sorted = group.sorted { $0.date < $1.date }
            amounts[key] = sorted.last!.amount
            for entry in sorted { record(entry.amount, on: Day(entry.date), for: key) }
        }
    }

    /// Adds up what every transaction did. A known balance corrects the sum, both after and before it.
    private mutating func follow(_ transactions: [Transaction], anchors: [BalanceEntry], account: UUID) {
        let effects = Dictionary(grouping: transactions.filter { Currency.isCashLike($0.currency) && $0.cashEffect != 0 }, by: \.currency)
        let known = Dictionary(grouping: anchors, by: \.currency)

        for currency in Set(effects.keys).union(known.keys) {
            let key = Key(accountID: account, currency: currency, pocket: "")
            let changes = (effects[currency] ?? []).sorted { $0.date < $1.date }
            var points = (known[currency] ?? []).sorted { $0.date < $1.date }[...]

            var running = Decimal(0)
            if let first = points.first {
                running = first.amount - changes.filter { $0.date <= first.date }.reduce(0) { $0 + $1.cashEffect }
            }
            let hasAnchor = !points.isEmpty
            for change in changes {
                while let point = points.first, point.date < change.date {
                    running = point.amount
                    record(running, on: Day(point.date), for: key)
                    points.removeFirst()
                }
                running += change.cashEffect
                record(running, on: Day(change.date), for: key)
            }
            for point in points {
                running = point.amount
                record(running, on: Day(point.date), for: key)
            }

            if running < 0, !hasAnchor {
                // Without the earlier deposits the sum means nothing, so it is not counted.
                if running < -1 { incomplete.insert(account) }
                running = 0
                steps[key] = steps[key]?.map { Step(day: $0.day, amount: max($0.amount, 0)) }
            }
            amounts[key] = running
        }
    }

    private mutating func record(_ amount: Decimal, on day: Day, for key: Key) {
        let step = Step(day: day, amount: amount.doubleValue)
        if let last = steps[key]?.last, last.day == day { steps[key]![steps[key]!.count - 1] = step }
        else { steps[key, default: []].append(step) }
    }
}
