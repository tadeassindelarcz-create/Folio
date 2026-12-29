import Foundation

public struct Sheet: Equatable, Sendable {
    public var name: String
    public var rows: [[String]]

    public init(name: String, rows: [[String]]) {
        self.name = name
        self.rows = rows
    }
}

/// A statement file after reading, before anybody has decided what it means.
public struct StatementDocument: Sendable {
    public enum Format: String, Sendable { case csv, excel, pdf }

    public var fileName: String
    public var format: Format
    /// Tables. For a PDF these are rebuilt from where the words sit on the page.
    public var sheets: [Sheet]
    /// Text lines, for PDFs only.
    public var lines: [String]

    public init(fileName: String, format: Format, sheets: [Sheet], lines: [String] = []) {
        self.fileName = fileName
        self.format = format
        self.sheets = sheets
        self.lines = lines
    }

    public static func read(fileName: String, data: Data) throws -> StatementDocument {
        // Some exchanges pack their CSV into an archive.
        if ZipArchive.looksLikeZip(data), let packed = packedStatement(in: data) { return try readFile(packed.name, packed.data) }
        return try readFile(fileName, data)
    }

    /// The largest statement in an archive, or nil when it is a workbook or something else.
    private static func packedStatement(in data: Data) -> (name: String, data: Data)? {
        guard let archive = try? ZipArchive(data) else { return nil }
        let files = archive.names.filter { name in
            !name.hasPrefix("__MACOSX") && [".csv", ".xlsx", ".pdf"].contains { name.lowercased().hasSuffix($0) }
        }
        return files.compactMap { name in (try? archive.contents(of: name)).flatMap { $0 }.map { (name: name, data: $0) } }
            .max { $0.data.count < $1.data.count }
    }

    private static func readFile(_ fileName: String, _ data: Data) throws -> StatementDocument {
        guard !data.isEmpty else { throw ImportError.empty }
        let head = [UInt8](data.prefix(8))

        if head.starts(with: Array("%PDF".utf8)) {
            let pages = try PDFTextExtractor.pages(in: data)
            let lines = pages.flatMap { PDFLayout.lines($0).map(\.text) }
            guard !lines.isEmpty else { throw ImportError.scannedPDF }
            return StatementDocument(fileName: fileName, format: .pdf, sheets: PDFLayout.tables(pages), lines: lines)
        }
        if ZipArchive.looksLikeZip(data) {
            guard let sheets = try? XLSXReader.read(data), sheets.contains(where: { !$0.rows.isEmpty })
            else { throw ImportError.unreadable }
            return StatementDocument(fileName: fileName, format: .excel, sheets: sheets)
        }
        if head == [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] { throw ImportError.legacyExcel }

        guard let rows = CSVReader.read(data) else { throw ImportError.unreadable }
        guard !rows.isEmpty else { throw ImportError.empty }
        return StatementDocument(fileName: fileName, format: .csv, sheets: [Sheet(name: "", rows: rows)])
    }
}

public enum ImportError: Error, Equatable, Sendable {
    case empty
    /// A known layout with nothing in it that could be used.
    case nothingFound(String)
    case unreadable
    case legacyExcel
    case passwordProtected
    case scannedPDF
    case pdfUnsupported
    case notRecognized
    /// The right app, but an export that cannot rebuild the holdings.
    case wrongExport(String)
}

extension ImportError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .empty: "The file is empty."
        case .nothingFound(let source):
            "This looks like a statement from \(source), but there are no transactions in it that Folio can read. If there should be some, export it again as CSV or Excel."
        case .unreadable: "The file could not be read. It may be damaged or not be a statement."
        case .legacyExcel: "This is an old Excel file (.xls). Save it as .xlsx or .csv and try again."
        case .passwordProtected: "The PDF is protected with a password. Save a copy without one and try again."
        case .scannedPDF: "The PDF holds pictures instead of text, so there is nothing to read. Export it again from the app, or use CSV or Excel."
        case .pdfUnsupported: "PDFs can only be read on a Mac."
        case .notRecognized: "This layout is new to Folio. You can match its columns by hand."
        case .wrongExport(let advice): advice
        }
    }
}

/// Column titles reduced to plain lowercase words, so that "Price / share" and "price share" match.
enum HeaderText {
    static func fold(_ text: String) -> String {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .posix)
            .replacingOccurrences(of: "ł", with: "l").lowercased()
        var result = ""
        var gap = false
        for character in plain {
            if character.isLetter || character.isNumber {
                if gap && !result.isEmpty { result.append(" ") }
                result.append(character)
                gap = false
            } else {
                gap = true
            }
        }
        return result
    }
}

/// A header row and the rows below it.
struct Table {
    struct Row {
        /// Position in the file, counted from one, for messages.
        var number: Int
        var cells: [String]

        subscript(column: Int?) -> String {
            guard let column, cells.indices.contains(column) else { return "" }
            return cells[column].trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    var rawHeader: [String]
    var header: [String]
    var rows: [Row]

    init(sheet: Sheet, headerRow: Int) {
        rawHeader = sheet.rows[headerRow]
        header = rawHeader.map(HeaderText.fold)
        rows = sheet.rows.indices.dropFirst(headerRow + 1).map { Row(number: $0 + 1, cells: sheet.rows[$0]) }
    }

    /// Finds the first row that has every one of `required`. Each requirement lists the accepted titles.
    static func find(in sheet: Sheet, required: [[String]], searching limit: Int = 60) -> Table? {
        for index in sheet.rows.indices.prefix(limit) {
            let header = Set(sheet.rows[index].map(HeaderText.fold))
            if required.allSatisfy({ $0.contains(where: header.contains) }) { return Table(sheet: sheet, headerRow: index) }
        }
        return nil
    }

    /// The first column with one of these titles, in order of preference.
    func column(_ titles: String...) -> Int? { column(titles) }

    func column(_ titles: [String]) -> Int? {
        for title in titles { if let index = header.firstIndex(of: title) { return index } }
        return nil
    }

    func column(startingWith prefix: String) -> Int? { header.firstIndex { $0.hasPrefix(prefix) } }

    /// Every value in the given columns, for working out number and date styles.
    func samples(_ columns: [Int?]) -> [String] {
        let wanted = columns.compactMap { $0 }
        return rows.prefix(2000).flatMap { row in wanted.map { row[$0] } }
    }
}
