import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Reads the cell text of every sheet in an Excel workbook. Dates come out as
/// `yyyy-MM-dd HH:mm:ss`, everything else as it is stored.
enum XLSXReader {
    static func read(_ data: Data) throws -> [Sheet] {
        let archive = try ZipArchive(data)
        guard let workbook = try archive.contents(of: "xl/workbook.xml") else { throw ZipArchive.Failure.notAnArchive }

        let names = WorkbookParser.parse(workbook)
        let links = try archive.contents(of: "xl/_rels/workbook.xml.rels").map(RelationshipParser.parse) ?? [:]
        let shared = try archive.contents(of: "xl/sharedStrings.xml").map(SharedStringsParser.parse) ?? []
        let dateStyles = try archive.contents(of: "xl/styles.xml").map(StylesParser.parse) ?? []

        return try names.enumerated().compactMap { index, sheet in
            let target = links[sheet.relationship] ?? "worksheets/sheet\(index + 1).xml"
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            guard let xml = try archive.contents(of: path) else { return nil }
            return Sheet(name: sheet.name, rows: SheetParser.parse(xml, shared: shared, dateStyles: dateStyles))
        }
    }

    /// 31 December 9999, the last date that Excel knows.
    private static let lastDate = 2_958_465.999_99

    /// Turns an Excel serial date into text. Day 60 is Excel's fictional 29 February 1900.
    static func dateText(serial: Double) -> String {
        let whole = Int(serial.rounded(.down))
        let day = Day(year: 1899, month: 12, day: 30).advanced(by: whole).civil
        let seconds = Int(((serial - Double(whole)) * 86_400).rounded())
        let date = String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
        guard seconds > 0 else { return date }
        return date + String(format: " %02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    /// Passes XML events on to a subclass.
    private class Handler: NSObject, XMLParserDelegate {
        func run(_ data: Data) {
            let parser = XMLParser(data: data)
            parser.shouldProcessNamespaces = true
            parser.delegate = self
            _ = parser.parse()
        }

        func start(_ element: String, _ attributes: [String: String]) {}
        func characters(_ string: String) {}
        func end(_ element: String) {}

        func parser(
            _ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            start(element, attributes)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { characters(string) }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            end(element)
        }
    }

    private final class WorkbookParser: Handler {
        var sheets: [(name: String, relationship: String)] = []

        static func parse(_ data: Data) -> [(name: String, relationship: String)] {
            let handler = WorkbookParser()
            handler.run(data)
            return handler.sheets
        }

        override func start(_ element: String, _ attributes: [String: String]) {
            guard element == "sheet" else { return }
            let relationship = attributes.first { $0.key == "id" || $0.key.hasSuffix(":id") }?.value ?? ""
            sheets.append((attributes["name"] ?? "Sheet", relationship))
        }
    }

    private final class RelationshipParser: Handler {
        var targets: [String: String] = [:]

        static func parse(_ data: Data) -> [String: String] {
            let handler = RelationshipParser()
            handler.run(data)
            return handler.targets
        }

        override func start(_ element: String, _ attributes: [String: String]) {
            if element == "Relationship", let id = attributes["Id"], let target = attributes["Target"] { targets[id] = target }
        }
    }

    private final class SharedStringsParser: Handler {
        var strings: [String] = []
        private var current = ""
        private var collecting = false
        private var phoneticDepth = 0

        static func parse(_ data: Data) -> [String] {
            let handler = SharedStringsParser()
            handler.run(data)
            return handler.strings
        }

        override func start(_ element: String, _ attributes: [String: String]) {
            switch element {
            case "si": current = ""
            case "rPh": phoneticDepth += 1
            case "t": collecting = phoneticDepth == 0
            default: break
            }
        }

        override func characters(_ string: String) { if collecting { current += string } }

        override func end(_ element: String) {
            switch element {
            case "si": strings.append(current)
            case "rPh": phoneticDepth -= 1
            case "t": collecting = false
            default: break
            }
        }
    }

    /// Finds which cell styles show a number as a date.
    private final class StylesParser: Handler {
        var isDate: [Bool] = []
        private var customFormats: [Int: Bool] = [:]
        private var inCellFormats = false

        static func parse(_ data: Data) -> [Bool] {
            let handler = StylesParser()
            handler.run(data)
            return handler.isDate
        }

        override func start(_ element: String, _ attributes: [String: String]) {
            switch element {
            case "numFmt":
                guard let id = attributes["numFmtId"].flatMap({ Int($0) }), let code = attributes["formatCode"] else { return }
                customFormats[id] = Self.describesDate(code)
            case "cellXfs": inCellFormats = true
            case "xf" where inCellFormats:
                let id = attributes["numFmtId"].flatMap { Int($0) } ?? 0
                isDate.append(customFormats[id] ?? ((14...22).contains(id) || (45...47).contains(id)))
            default: break
            }
        }

        override func end(_ element: String) {
            if element == "cellXfs" { inCellFormats = false }
        }

        private static func describesDate(_ format: String) -> Bool {
            var bare = ""
            var quoted = false
            var bracketed = false
            for character in format {
                switch character {
                case "\"": quoted.toggle()
                case "[": bracketed = true
                case "]": bracketed = false
                default: if !quoted && !bracketed { bare.append(character) }
                }
            }
            let lower = bare.lowercased()
            return lower.contains("y") || lower.contains("d") || lower.contains("h:") || lower.contains("mm:ss")
        }
    }

    private final class SheetParser: Handler {
        private let shared: [String]
        private let dateStyles: [Bool]
        private var rows: [[String]] = []
        private var row: [String] = []
        private var column = 0
        private var type = ""
        private var style = 0
        private var text = ""
        private var collecting = false

        init(shared: [String], dateStyles: [Bool]) {
            self.shared = shared
            self.dateStyles = dateStyles
        }

        static func parse(_ data: Data, shared: [String], dateStyles: [Bool]) -> [[String]] {
            let handler = SheetParser(shared: shared, dateStyles: dateStyles)
            handler.run(data)
            return handler.rows
        }

        override func start(_ element: String, _ attributes: [String: String]) {
            switch element {
            case "row": row = []
            case "c":
                column = attributes["r"].flatMap(Self.columnIndex) ?? row.count
                type = attributes["t"] ?? "n"
                style = attributes["s"].flatMap { Int($0) } ?? 0
                text = ""
            case "v", "t": collecting = true
            default: break
            }
        }

        override func characters(_ string: String) { if collecting { text += string } }

        override func end(_ element: String) {
            switch element {
            case "v", "t": collecting = false
            case "c":
                guard column < 1000 else { return }
                while row.count <= column { row.append("") }
                row[column] = value()
            case "row":
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            default: break
            }
        }

        private func value() -> String {
            switch type {
            case "s": return Int(text).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? ""
            case "str", "inlineStr", "d", "e": return text
            case "b": return text == "1" ? "TRUE" : "FALSE"
            default:
                if dateStyles.indices.contains(style), dateStyles[style], let serial = Double(text), serial > 0, serial <= XLSXReader.lastDate {
                    return XLSXReader.dateText(serial: serial)
                }
                // Excel stores 0.1 + 0.2 style noise; 15 digits is what it shows.
                if text.count > 15, let number = Double(text) { return Decimal(string: String(format: "%.15g", number), locale: .posix)?.plainText ?? text }
                return text
            }
        }

        /// "BC12" is column 54, counted from zero. Counting stops beyond the widest sheet that Excel allows.
        private static func columnIndex(_ reference: String) -> Int? {
            var index = 0
            for scalar in reference.unicodeScalars {
                guard ("A"..."Z").contains(scalar), index < 20_000 else { break }
                index = index * 26 + Int(scalar.value) - 64
            }
            return index > 0 ? index - 1 : nil
        }
    }
}
