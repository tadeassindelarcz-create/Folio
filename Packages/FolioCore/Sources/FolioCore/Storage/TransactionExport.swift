import Foundation

/// Writes transactions for a spreadsheet or another app. Folio's own import understands the file too.
public enum TransactionExport {
    private static let titles = [
        "Date (UTC)", "Account", "Type", "Ticker", "ISIN", "Name", "Quantity", "Price", "Amount", "Currency", "Fee", "Tax", "Price currency", "Note",
    ]

    public static func csv(_ library: Library) -> String {
        let accounts = Dictionary(library.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let instruments = Dictionary(library.instruments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = library.transactions.sorted { $0.date < $1.date }.map { transaction -> [String] in
            let instrument = transaction.instrumentID.flatMap { instruments[$0] }
            func text(_ number: Decimal) -> String { number == 0 ? "" : number.plainText }
            return [
                stamp(transaction.date), accounts[transaction.accountID]?.name ?? "", transaction.kind.title, instrument?.symbol ?? "",
                instrument?.isin ?? "", instrument?.name ?? "", text(transaction.quantity), transaction.price?.plainText ?? "",
                transaction.grossAmount?.plainText ?? "", transaction.currency, text(transaction.fee), text(transaction.tax),
                transaction.price == nil ? "" : transaction.priceCurrency ?? transaction.currency, transaction.note,
            ]
        }
        return CSVReader.write([titles] + rows)
    }

    private static func stamp(_ date: Date) -> String {
        let seconds = Int(date.timeIntervalSince1970) - Int(Day(date).start.timeIntervalSince1970)
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        return "\(Day(date).text) \(two(seconds / 3600)):\(two(seconds / 60 % 60)):\(two(seconds % 60))"
    }
}
