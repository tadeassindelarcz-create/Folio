import Foundation

/// Prices and exchange rates from last time, so that the app opens with numbers instead of gaps.
/// Everything in it can be fetched again.
public struct MarketCache: Sendable {
    private struct Contents: Codable {
        static let currentVersion = 1
        var version = currentVersion
        var prices: PriceBook
        var rates: RateTable
    }

    public let file: URL

    public init(file: URL = MarketCache.defaultFile) { self.file = file }

    public static var defaultFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "Folio/Market.json")
    }

    public func load() -> (prices: PriceBook, rates: RateTable)? {
        guard let data = try? Data(contentsOf: file), let contents = try? JSONDecoder().decode(Contents.self, from: data),
            contents.version == Contents.currentVersion
        else { return nil }
        return (contents.prices, contents.rates)
    }

    public func save(prices: PriceBook, rates: RateTable) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Contents(prices: prices, rates: rates)).write(to: file, options: .atomic)
    }

    public func clear() { try? FileManager.default.removeItem(at: file) }
}
