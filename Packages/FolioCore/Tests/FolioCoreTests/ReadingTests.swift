import Foundation
import Testing

@testable import FolioCore

@Suite struct LooseNumberTests {
    @Test(arguments: [
        ("1234.56", "1234.56"), ("$1,234.56", "1234.56"), ("1.234,56 €", "1234.56"), ("1 234,56 Kč", "1234.56"),
        ("1\u{A0}234,56", "1234.56"), ("1'234.56", "1234.56"), ("-€30.93", "-30.93"), ("€-30.93", "-30.93"), ("(0.01)", "-0.01"),
        ("12.50-", "-12.50"), ("\u{2212}5", "-5"), ("0,76672417", "0.76672417"), ("1.2E-5", "0.000012"), ("5e-08", "0.00000005"),
        ("1,234,567", "1234567"), ("1.234.567", "1234567"), ("89,162.28 SEK", "89162.28"), ("0.01BTC", "0.01"), ("US$85.11", "85.11"),
        ("+7", "7"), (".5", "0.5"), ("0.000", "0"),
    ])
    func readsAmounts(text: String, expected: String) {
        #expect(LooseNumber.parse(text) == d(expected))
    }

    @Test(arguments: ["", "-", "abc", "2024-01-02", "12:30", "Bought 5 shares", "1/2", "€"])
    func rejectsOtherText(text: String) {
        #expect(LooseNumber.parse(text) == nil)
    }

    @Test func readsTheCurrencyNextToTheNumber() {
        #expect(LooseNumber.parseMoney("89,162.28 SEK")?.currency == "SEK")
        #expect(LooseNumber.parseMoney("-€30.93")?.currency == "EUR")
        #expect(LooseNumber.parseMoney("USD 179.74")?.currency == "USD")
        #expect(LooseNumber.parseMoney("US$5")?.currency == "USD")
        #expect(LooseNumber.parseMoney("5")?.currency == nil)
    }

    @Test func otherNumbersInTheColumnSettleAnUnclearMark() {
        // "1.234" alone could be either. A neighbour with a decimal comma decides.
        #expect(LooseNumber.detectMark(in: ["1.234", "2,50"]) == .comma)
        #expect(LooseNumber.detectMark(in: ["1,234", "2.50"]) == .point)
        #expect(LooseNumber.parse("1.234", mark: .comma) == 1234)
        #expect(LooseNumber.parse("1.234", mark: .point) == d("1.234"))
    }
}

@Suite struct StatementDateTests {
    @Test(arguments: [
        ("2024-03-05 14:30:15", 14, 30, 15), ("2024-03-05T14:30:15.123456Z", 14, 30, 15), ("05.03.2024 14:30:15", 14, 30, 15),
        ("5 Mar 2024 14:30:15 GMT", 14, 30, 15), ("Mar 5, 2024, 2:30:15 PM", 14, 30, 15), ("2024-03-05T16:30:15+02:00", 14, 30, 15),
        ("20240305 143015", 14, 30, 15), ("2024-03-05, 14:30:15", 14, 30, 15), ("05-03-2024 14:30", 14, 30, 0),
    ])
    func readsDateAndTime(text: String, hour: Int, minute: Int, second: Int) throws {
        let value = try #require(StatementDate.parse(text, order: .dayFirst))
        #expect(abs(value.date.timeIntervalSince(at(2024, 3, 5, hour, minute, second))) < 1)
        #expect(value.hasTime)
    }

    @Test(arguments: ["2024-03-05", "05/03/2024", "5. März 2024", "5 mars 2024", "20240305", "5. března 2024", "05.03.24"])
    func readsDateOnly(text: String) throws {
        let value = try #require(StatementDate.parse(text, order: .dayFirst))
        #expect(Day(value.date) == Day(year: 2024, month: 3, day: 5))
        #expect(!value.hasTime)
    }

    @Test func aDayAboveTwelveSettlesTheOrder() {
        #expect(StatementDate.detectOrder(in: ["01/02/2024", "01/25/2024"]) == .monthFirst)
        #expect(StatementDate.detectOrder(in: ["01/02/2024", "25/01/2024"]) == .dayFirst)
        #expect(StatementDate.parse("01/02/2024", order: .monthFirst).map { Day($0.date) } == Day(year: 2024, month: 1, day: 2))
    }

    @Test(arguments: ["", "hello", "32/01/2024", "2024-13-01", "12.5", "1234567890"])
    func rejectsOtherText(text: String) {
        #expect(StatementDate.parse(text, order: .dayFirst) == nil)
    }
}

@Suite struct DayTests {
    @Test func roundTripsAcrossLeapYearsAndCenturies() {
        for index in stride(from: -40_000, through: 40_000, by: 17) {
            let civil = Day(index: index).civil
            #expect(Day(year: civil.year, month: civil.month, day: civil.day).index == index)
        }
        #expect(Day(year: 2024, month: 2, day: 29).advanced(by: 1) == Day(year: 2024, month: 3, day: 1))
        #expect(Day(year: 2026, month: 12, day: 26).isWeekend)
        #expect(!Day(year: 2026, month: 12, day: 28).isWeekend)
    }

    @Test func impossibleDatesStayInReach() {
        for seconds in [1e300, -1e300, .infinity, .nan] {
            #expect(abs(Day(Date(timeIntervalSince1970: seconds)).index) == 1_000_000)
        }
    }

    @Test func seriesFindsTheLastKnownValue() {
        let series = DaySeries([(Day(index: 10), 1.5), (Day(index: 13), 2), (Day(index: 14), .nan)])
        #expect(series.value(onOrBefore: Day(index: 9)) == nil)
        #expect(series.value(onOrBefore: Day(index: 10)) == 1.5)
        #expect(series.value(onOrBefore: Day(index: 12)) == 1.5)
        #expect(series.value(onOrBefore: Day(index: 99)) == 2)
    }
}

@Suite struct CSVReaderTests {
    @Test func readsQuotesLineBreaksAndSemicolons() throws {
        let rows = try #require(CSVReader.read(Data("a;b;c\r\n\"x;1\";\"say \"\"hi\"\"\";\"two\nlines\"\r\n".utf8)))
        #expect(rows == [["a", "b", "c"], ["x;1", "say \"hi\"", "two\nlines"]])
    }

    @Test func readsTabsAndByteOrderMarks() throws {
        #expect(CSVReader.read(Data([0xEF, 0xBB, 0xBF] + Array("a\tb\n1\t2".utf8))) == [["a", "b"], ["1", "2"]])
        let utf16 = try #require("a,b\n1,ž".data(using: .utf16LittleEndian))
        #expect(CSVReader.read(Data([0xFF, 0xFE]) + utf16) == [["a", "b"], ["1", "ž"]])
    }

    @Test func readsWindowsEncodedText() throws {
        let data = try #require("Datum;Betrag\n01.02.2024;5 €".data(using: .windowsCP1252))
        #expect(CSVReader.read(data)?.last == ["01.02.2024", "5 €"])
    }

    @Test func writtenFilesReadBackUnchanged() {
        let rows = [["Date", "Note"], ["2024-01-02", "a \"quoted\", note\nwith a break"], ["", "ř"]]
        #expect(CSVReader.read(Data(CSVReader.write(rows).utf8)) == rows)
    }
}

@Suite struct ExcelTests {
    @Test func readsTextNumbersAndDates() throws {
        let sheets = try XLSXReader.read(fixture("xtb.xlsx"))
        #expect(sheets.map(\.name) == ["CASH OPERATION HISTORY", "OPEN POSITION"])
        let rows = try #require(sheets.first).rows
        #expect(rows.contains { $0.contains("Test Person") && $0.contains("EUR") && $0.contains("812.4") })
        #expect(rows.contains { $0.contains("9002") && $0.contains("2025-01-03 10:30:05") && $0.contains("-120.6") })
    }

    @Test func copesWithCellsThatMakeNoSense() throws {
        let sheets = try XLSXReader.read(archive([
            ("xl/workbook.xml", #"<workbook><sheets><sheet name="One"/></sheets></workbook>"#),
            ("xl/styles.xml", #"<styleSheet><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>"#),
            ("xl/worksheets/sheet1.xml", """
                <worksheet><sheetData><row><c r="A1" s="1"><v>45000.5</v></c><c r="B1" s="1"><v>1e300</v></c>
                <c r="ZZZZZZZZZZZZZZZZZZZZZZ1"><v>7</v></c><c r="D1"><v>8</v></c></row></sheetData></worksheet>
                """),
        ]))
        #expect(sheets == [Sheet(name: "One", rows: [["2023-03-15 12:00:00", "1e300", "", "8"]])])
    }

    @Test func opensStatementsInArchives() throws {
        let text = "Date,Symbol,Quantity\n2025-01-03,AAPL,2\n"
        let data = archive([("__MACOSX/._ledgers.csv", String(repeating: "x", count: 200)), ("notes.csv", "a,b\n"), ("out/ledgers.csv", text)])
        let document = try StatementDocument.read(fileName: "export.zip", data: data)
        #expect(document.fileName == "out/ledgers.csv")
        #expect(document.sheets == [Sheet(name: "", rows: [["Date", "Symbol", "Quantity"], ["2025-01-03", "AAPL", "2"]])])
        #expect(throws: ImportError.unreadable) { try StatementDocument.read(fileName: "photos.zip", data: archive([("a.jpg", "x")])) }
    }

    @Test func reportsFilesItCannotRead() {
        #expect(throws: ImportError.empty) { try StatementDocument.read(fileName: "a.csv", data: Data()) }
        #expect(throws: ImportError.unreadable) { try StatementDocument.read(fileName: "a.xlsx", data: Data([0x50, 0x4B, 3, 4, 9, 9])) }
        #expect(throws: ImportError.legacyExcel) {
            try StatementDocument.read(fileName: "a.xls", data: Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0]))
        }
    }
}

@Suite struct PriceDecimalsTests {
    @Test(arguments: [(96_850.0, 2), (1.0, 2), (0.0, 2), (0.5123, 4), (0.05, 5), (0.000_012_34, 8), (-0.5, 4), (1e-15, 12)])
    func smallPricesKeepTheirDigits(price: Double, decimals: Int) {
        #expect(price.priceDecimals == decimals)
    }
}
