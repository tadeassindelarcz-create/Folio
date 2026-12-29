import Foundation

/// Reads delimited text. Handles quotes, embedded line breaks, byte order marks and the
/// delimiters and encodings that European brokers use.
public enum CSVReader {
    public static func read(_ data: Data) -> [[String]]? {
        guard let text = decode(data) else { return nil }
        return parse(text, delimiter: detectDelimiter(text))
    }

    static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(4))
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: data.dropFirst(3), encoding: .utf8) }
        if bytes.starts(with: [0xFF, 0xFE]) { return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) }
        if bytes.starts(with: [0xFE, 0xFF]) { return String(data: data.dropFirst(2), encoding: .utf16BigEndian) }
        // A zero byte means this is not text at all.
        if data.prefix(4096).contains(0) { return nil }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1250)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
    }

    /// Picks the delimiter that splits the first lines most consistently.
    static func detectDelimiter(_ text: String) -> Character {
        let candidates: [Character] = [",", ";", "\t", "|"]
        var counts: [Character: [Int]] = [:]
        var current: [Character: Int] = [:]
        var quoted = false
        var lines = 0
        for character in text {
            if character == "\"" { quoted.toggle(); continue }
            if quoted { continue }
            if character.isNewline {
                for candidate in candidates { counts[candidate, default: []].append(current[candidate] ?? 0) }
                current = [:]
                lines += 1
                if lines == 40 { break }
            } else if candidates.contains(character) {
                current[character, default: 0] += 1
            }
        }
        for candidate in candidates { counts[candidate, default: []].append(current[candidate] ?? 0) }

        var best: (delimiter: Character, score: Int) = (",", 0)
        for candidate in candidates {
            let perLine = (counts[candidate] ?? []).filter { $0 > 0 }
            guard !perLine.isEmpty else { continue }
            // Lines sharing the most common count, weighted by how many columns that gives.
            let frequency = Dictionary(grouping: perLine, by: { $0 }).mapValues(\.count)
            let score = frequency.map { $0.value * ($0.key + 1) }.max() ?? 0
            if score > best.score { best = (candidate, score) }
        }
        return best.delimiter
    }

    public static func parse(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.makeIterator()
        var pending: Character?

        func endRow() {
            row.append(field)
            field = ""
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
            row = []
        }

        while let character = pending ?? iterator.next() {
            pending = nil
            if quoted {
                if character == "\"" {
                    let next = iterator.next()
                    if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
                } else {
                    field.append(character)
                }
            } else if character == "\"" && field.trimmingCharacters(in: .whitespaces).isEmpty {
                field = ""
                quoted = true
            } else if character == delimiter {
                row.append(field)
                field = ""
            } else if character.isNewline {
                endRow()
            } else {
                field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    /// Writes rows as CSV, quoting only where needed.
    public static func write(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { cell in
                // A leading formula character would run as code when opened in a spreadsheet.
                let safe = cell.first.map { "=@".contains($0) } == true ? "'" + cell : cell
                let needsQuotes = safe.contains { $0 == "," || $0 == "\"" || $0.isNewline }
                return needsQuotes ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }
}
