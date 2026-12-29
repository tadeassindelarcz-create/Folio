import Foundation
import Testing

@testable import FolioCore

@Suite struct PDFLayoutTests {
    /// Lays words out in columns, seven points high.
    private func words(_ rows: [[(x: Double, text: String)]]) -> [PDFWord] {
        rows.enumerated().flatMap { index, row in
            row.flatMap { cell in
                var x = cell.x
                return cell.text.split(separator: " ").map { word in
                    defer { x += Double(word.count) * 4 + 2 }
                    return PDFWord(text: String(word), x: x, y: 700 - Double(index) * 15, width: Double(word.count) * 4, height: 7)
                }
            }
        }
    }

    @Test func wordsBecomeLinesFromTopToBottom() {
        var mixed = words([[(40, "Account statement")], [(40, "Date"), (120, "Amount")]])
        mixed.reverse()
        mixed[0].y += 1.5  // Baselines are never exactly equal
        #expect(PDFLayout.lines(mixed).map(\.text) == ["Account statement", "Date Amount"])
    }

    @Test func cellsStayInTheirColumnWhenOthersAreEmpty() {
        let page = words([
            [(40, "Example Broker")],
            [(40, "Date"), (120, "Type"), (200, "ISIN"), (300, "Quantity"), (380, "Price"), (450, "Amount")],
            [(40, "2025-01-02"), (120, "Buy"), (200, "IE00BK5BQT80"), (310, "10"), (380, "120.5"), (450, "1205")],
            [(40, "2025-01-03"), (120, "Deposit"), (455, "500")],
        ])
        let sheet = PDFLayout.tables([page])[0]
        #expect(sheet.rows[0] == ["Date", "Type", "ISIN", "Quantity", "Price", "Amount"])
        #expect(sheet.rows[1] == ["2025-01-02", "Buy", "IE00BK5BQT80", "10", "120.5", "1205"])
        #expect(sheet.rows[2] == ["2025-01-03", "Deposit", "", "", "", "500"])
        let mapping = ColumnMapping.guess(for: sheet)
        #expect(mapping.read(sheet, assumedCurrency: "EUR").kinds == [.buy, .deposit])
    }

    #if canImport(PDFKit)
    /// Reads a PDF the way the app does. When that fails, the lines show what went wrong.
    private func statement(_ name: String) throws -> ParsedStatement {
        let file = try StatementDocument.read(fileName: name, data: fixture(name))
        do { return try StatementImporter.parse(file) } catch {
            Issue.record("\(error) in:\n\(file.lines.joined(separator: "\n"))")
            throw error
        }
    }

    @Test func readsARealRevolutPDF() throws {
        let statement = try statement("revolut-stocks.pdf")
        #expect(statement.source == .revolutStocks)
        #expect(statement.kinds == [.deposit, .buy, .sell, .fee])
        #expect(statement.holdings == ["VWCE": d("1.5")])
        #expect(statement.closingPositions.first?.instrument.isin == "IE00BK5BQT80")
        // It opens with 10, and 300 − 272 + 68.98 − 0.50 is added.
        #expect(statement.cash("EUR") == d("96.48"))
        #expect(statement.balances.map(\.amount) == [10, d("106.48")])
    }

    @Test func readsAPageStoredSideways() throws {
        let statement = try statement("degiro-transactions.pdf")
        #expect(statement.source == .degiro)
        #expect(statement.entries.map(\.quantity) == [10, 2])
        #expect(statement.entries.map(\.amount) == [d("1102.5"), 430])
        #expect(statement.entries.map(\.fee) == [3, d("3.07")])
    }
    #else
    @Test func saysThatPDFsNeedAMac() {
        #expect(throws: ImportError.pdfUnsupported) {
            try StatementDocument.read(fileName: "a.pdf", data: fixture("revolut-stocks.pdf"))
        }
    }
    #endif
}
