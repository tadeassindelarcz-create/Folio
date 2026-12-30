import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The European Central Bank's reference rates: units of each currency for one euro, every working day since 1999.
enum CentralBankRates {
    /// The full history: a zip archive with one CSV file.
    static func history(fromArchive data: Data) throws -> [String: DaySeries] {
        let archive = try ZipArchive(data)
        guard let name = archive.names.first(where: { $0.hasSuffix(".csv") }), let text = try archive.contents(of: name) else {
            throw MarketError.badResponse
        }
        return try history(fromCSV: String(decoding: text, as: UTF8.self))
    }

    static func history(fromCSV text: String) throws -> [String: DaySeries] {
        let lines = text.split(whereSeparator: \.isNewline)
        guard let header = lines.first?.split(separator: ",", omittingEmptySubsequences: false).map({ $0.trimmingCharacters(in: .whitespaces) }),
            header.first == "Date"
        else { throw MarketError.badResponse }
        var points = [[(day: Day, value: Double)]](repeating: [], count: header.count)
        for line in lines.dropFirst() {
            let cells = line.split(separator: ",", omittingEmptySubsequences: false)
            guard let first = cells.first, let day = day(first) else { continue }
            for index in cells.indices.dropFirst() where index < header.count {
                // Currencies that did not exist yet are "N/A".
                if let rate = Double(cells[index].trimmingCharacters(in: .whitespaces)) { points[index].append((day, rate)) }
            }
        }
        let rates = zip(header, points).filter { !$0.0.isEmpty && !$0.1.isEmpty }.map { ($0.0, DaySeries($0.1)) }
        guard !rates.isEmpty else { throw MarketError.badResponse }
        return Dictionary(rates, uniquingKeysWith: { first, _ in first })
    }

    /// The last 90 days, as XML.
    static func recent(fromXML data: Data) throws -> [String: DaySeries] {
        let handler = Handler()
        let parser = XMLParser(data: data)
        parser.delegate = handler
        guard parser.parse(), !handler.points.isEmpty else { throw MarketError.badResponse }
        return handler.points.mapValues { DaySeries($0) }
    }

    private static func day(_ text: some StringProtocol) -> Day? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? Day(year: parts[0], month: parts[1], day: parts[2]) : nil
    }

    private final class Handler: NSObject, XMLParserDelegate {
        var points: [String: [(day: Day, value: Double)]] = [:]
        private var current: Day?

        func parser(
            _ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            if let time = attributes["time"] { current = CentralBankRates.day(time) }
            if let currency = attributes["currency"], let rate = attributes["rate"].flatMap(Double.init), let current {
                points[currency, default: []].append((current, rate))
            }
        }
    }
}
