import Foundation

/// A word on a PDF page. The origin is the bottom left corner, as in the PDF itself.
public struct PDFWord: Equatable, Sendable {
    public var text: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var maxX: Double { x + width }
    var midY: Double { y + height / 2 }
}

public struct PDFLine: Sendable {
    public var words: [PDFWord]
    public var text: String { words.map(\.text).joined(separator: " ") }
}

/// Rebuilds lines and tables from loose words. A PDF does not store either; it only says what is drawn where.
public enum PDFLayout {
    public static func lines(_ words: [PDFWord]) -> [PDFLine] {
        var lines: [(midY: Double, height: Double, words: [PDFWord])] = []
        for word in words.sorted(by: { $0.midY > $1.midY }) where !word.text.isEmpty {
            if let last = lines.last, abs(last.midY - word.midY) < 0.5 * min(last.height, word.height) {
                lines[lines.count - 1].words.append(word)
            } else {
                lines.append((word.midY, word.height, [word]))
            }
        }
        return lines.map { PDFLine(words: $0.words.sorted { $0.x < $1.x }) }
    }

    struct Cell {
        var text: String
        var minX: Double
        var maxX: Double
    }

    /// Joins words that sit close together. A gap wider than a normal space starts a new cell.
    static func cells(in line: PDFLine) -> [Cell] {
        var cells: [Cell] = []
        var previous: PDFWord?
        for word in line.words {
            if let before = previous, word.x - before.maxX < 0.6 * max(word.height, before.height) {
                cells[cells.count - 1].text += " " + word.text
                cells[cells.count - 1].maxX = max(cells[cells.count - 1].maxX, word.maxX)
            } else {
                cells.append(Cell(text: word.text, minX: word.x, maxX: word.maxX))
            }
            previous = word
        }
        return cells
    }

    /// Finds the main table, using the line that looks most like column titles.
    static func tables(_ pages: [[PDFWord]]) -> [Sheet] {
        let lines = pages.flatMap { Self.lines($0).map(cells) }
        var best: (index: Int, score: Int)?
        for (index, line) in lines.enumerated() where line.count >= 3 {
            let score = line.filter { ColumnMapping.field(forTitle: $0.text) != nil }.count
            if score >= 3, score > best?.score ?? 0 { best = (index, score) }
        }
        guard let header = best.map({ lines[$0.index] }), let start = best?.index else { return [] }

        let titles = header.map(\.text)
        var rows = [titles]
        for line in lines[(start + 1)...] where line.map(\.text) != titles {
            var row = [String](repeating: "", count: header.count)
            for cell in line {
                let column = nearestColumn(to: cell, in: header)
                row[column] = row[column].isEmpty ? cell.text : row[column] + " " + cell.text
            }
            rows.append(row)
        }
        return [Sheet(name: "", rows: rows)]
    }

    private static func nearestColumn(to cell: Cell, in header: [Cell]) -> Int {
        func distance(_ column: Cell) -> Double {
            let overlap = min(cell.maxX, column.maxX) - max(cell.minX, column.minX)
            if overlap > 0 { return -overlap }
            return min(abs(cell.minX - column.minX), abs(cell.maxX - column.maxX), abs(cell.minX - column.maxX), abs(cell.maxX - column.minX))
        }
        return header.indices.min { distance(header[$0]) < distance(header[$1]) } ?? 0
    }
}
