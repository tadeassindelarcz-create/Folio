import Foundation
import Testing

@testable import FolioCore

/// Shorthand for exact numbers in expectations.
func d(_ text: String) -> Decimal { Decimal(string: text, locale: .posix)! }

func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
    Day(year: year, month: month, day: day).start.addingTimeInterval(Double(hour * 3600 + minute * 60 + second))
}

func document(_ text: String, name: String = "statement.csv") throws -> StatementDocument {
    try StatementDocument.read(fileName: name, data: Data(text.utf8))
}

func parse(_ text: String, name: String = "statement.csv") throws -> ParsedStatement {
    try StatementImporter.parse(document(text, name: name))
}

/// The text of a PDF, as the layout engine hands it to the parsers.
func parsePDF(_ text: String) throws -> ParsedStatement {
    let lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
    return try StatementImporter.parse(StatementDocument(fileName: "statement.pdf", format: .pdf, sheets: [], lines: lines))
}

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil))
    return try Data(contentsOf: url)
}

extension ParsedStatement {
    var kinds: [Transaction.Kind] { entries.map(\.kind) }
    func first(_ kind: Transaction.Kind) throws -> Entry { try #require(entries.first { $0.kind == kind }) }
    /// Units held at the end, by ticker or ISIN, if nothing was held before.
    var holdings: [String: Decimal] {
        entries.reduce(into: [:]) { result, entry in
            guard let instrument = entry.instrument else { return }
            let key = instrument.symbol.isEmpty ? instrument.isin ?? instrument.name : instrument.symbol
            switch entry.kind {
            case .buy, .reward, .transferIn, .split: result[key, default: 0] += entry.quantity
            case .sell, .transferOut, .fee, .tax: result[key, default: 0] -= entry.quantity
            default: break
            }
        }.filter { $0.value != 0 }
    }
    /// The money left in one currency if every entry is followed.
    func cash(_ currency: String) -> Decimal {
        entries.filter { $0.currency == currency }.reduce(0) { sum, entry in
            sum + Transaction(
                accountID: UUID(), kind: entry.kind, date: entry.date, quantity: entry.quantity, price: entry.price,
                priceCurrency: entry.priceCurrency, amount: entry.amount, fee: entry.fee, tax: entry.tax, currency: currency
            ).cashEffect
        }
    }
}
