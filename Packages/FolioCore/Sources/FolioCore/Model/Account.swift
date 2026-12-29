import Foundation

public struct Account: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case brokerage, crypto, bank, savings

        public var title: String {
            switch self {
            case .brokerage: "Broker"
            case .crypto: "Crypto"
            case .bank: "Bank account"
            case .savings: "Savings"
            }
        }

        /// Bank and savings accounts hold money only.
        public var holdsInvestments: Bool { self == .brokerage || self == .crypto }
    }

    public enum CashPolicy: String, Codable, Sendable {
        /// Cash follows every buy, sale, deposit and dividend. Used when a statement lists them all.
        case followsTransactions
        /// Cash is only what was typed in or read from a statement balance.
        case enteredBalances
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var institution: String
    public var currency: String
    public var cashPolicy: CashPolicy

    public init(
        id: UUID = UUID(), name: String, kind: Kind, institution: String = "", currency: String,
        cashPolicy: CashPolicy = .enteredBalances
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.institution = institution
        self.currency = currency
        self.cashPolicy = cashPolicy
    }
}

/// A known amount of money in an account at a point in time.
public struct BalanceEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var accountID: UUID
    public var date: Date
    @Exact public var amount: Decimal
    public var currency: String
    /// Separates sub-accounts that a statement reports side by side, such as "Current" and "Savings".
    public var pocket: String
    public var importID: UUID?

    public init(
        id: UUID = UUID(), accountID: UUID, date: Date, amount: Decimal, currency: String,
        pocket: String = "", importID: UUID? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.date = date
        self._amount = Exact(wrappedValue: amount)
        self.currency = currency
        self.pocket = pocket
        self.importID = importID
    }
}
