import Foundation

/// Reads what Yahoo Finance sends. No network code here, so that all of it can be tested.
enum YahooFeed {
    // MARK: Live prices

    /// One price from the live stream.
    struct Tick: Equatable {
        var symbol: String
        var price: Double
        var time: Date?
        var currency: String?
        var change: Double?
        var previousClose: Double?
        var session: Quote.Session?
    }

    static func subscription(_ symbols: [String]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: ["subscribe": symbols.sorted()], options: [.withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func unsubscription(_ symbols: [String]) -> String {
        subscription(symbols).replacingOccurrences(of: "\"subscribe\"", with: "\"unsubscribe\"")
    }

    /// Messages are JSON around a base64 text around a protocol buffer.
    static func tick(from message: String) -> Tick? {
        struct Envelope: Decodable { var message: String }
        let packed = (try? JSONDecoder().decode(Envelope.self, from: Data(message.utf8)))?.message ?? message
        guard let data = Data(base64Encoded: packed) else { return nil }
        return tick(from: data)
    }

    static func tick(from data: Data) -> Tick? {
        // Fields that are zero are left out of the message, and zero stands for the pre-market session.
        var tick = Tick(symbol: "", price: 0, session: .pre)
        var reader = WireReader(data)
        while let field = reader.next() {
            switch (field.number, field.value) {
            case (1, .bytes(let bytes)): tick.symbol = String(decoding: bytes, as: UTF8.self)
            case (2, .float(let value)): tick.price = value.widened
            case (3, .integer(let value)): tick.time = Date(timeIntervalSince1970: Double(value.zigZag) / 1000)
            case (4, .bytes(let bytes)): tick.currency = String(decoding: bytes, as: UTF8.self)
            case (7, .integer(let value)): tick.session = [0: .pre, 1: .regular, 2: .post][value] ?? .closed
            case (12, .float(let value)): tick.change = value.widened
            case (16, .float(let value)): tick.previousClose = value.widened
            default: break
            }
        }
        guard !tick.symbol.isEmpty, tick.price.isFinite, tick.price > 0 else { return nil }
        return tick
    }

    // MARK: Charts

    struct Chart: Equatable {
        var symbol: String
        var name: String?
        var exchange: String?
        var assetClass: AssetClass?
        /// As the feed writes it: "GBp" for pence. The stream does not always repeat it.
        var unit: String
        var quote: Quote
        var history: PriceHistory
    }

    static func chart(from data: Data, now: Date = Date()) throws -> Chart {
        struct Response: Decodable {
            struct Container: Decodable {
                var result: [Result]?
                var error: Problem?
            }
            struct Problem: Decodable { var code: String?; var description: String? }
            struct Result: Decodable {
                var meta: Meta
                var timestamp: [Double]?
                var events: Events?
                var indicators: Indicators?
            }
            struct Meta: Decodable {
                var symbol: String
                var currency: String?
                var regularMarketPrice: Double?
                var regularMarketTime: Double?
                var chartPreviousClose: Double?
                var previousClose: Double?
                var gmtoffset: Double?
                var longName: String?
                var shortName: String?
                var fullExchangeName: String?
                var exchangeName: String?
                var instrumentType: String?
            }
            struct Events: Decodable { var splits: [String: Split]? }
            struct Split: Decodable { var date: Double; var numerator: Double; var denominator: Double }
            struct Indicators: Decodable { var quote: [Closes]? }
            struct Closes: Decodable { var close: [Double?]? }
            var chart: Container
        }

        let container = try JSONDecoder().decode(Response.self, from: data).chart
        guard let result = container.result?.first else {
            throw container.error?.code == "Not Found" ? MarketError.unknownSymbol : MarketError.badResponse
        }
        let meta = result.meta
        let (currency, scale) = Currency.normalize(meta.currency ?? "")
        let factor = scale.doubleValue
        guard !currency.isEmpty else { throw MarketError.badResponse }

        // Days are counted where the exchange is: Tokyo closes while it is still the day before in UTC.
        let offset = meta.gmtoffset ?? 0
        func day(_ timestamp: Double) -> Day { Day(Date(timeIntervalSince1970: timestamp + offset)) }
        let closes = result.indicators?.quote?.first?.close ?? []
        let points = zip(result.timestamp ?? [], closes).compactMap { timestamp, close in
            close.map { (day: day(timestamp), value: $0 * factor) }
        }
        let series = DaySeries(points)
        let marketTime = meta.regularMarketTime ?? now.timeIntervalSince1970
        guard let price = meta.regularMarketPrice.map({ $0 * factor }) ?? series.last?.value, price > 0 else {
            throw MarketError.noPrice
        }
        // The close before the chart begins is only yesterday's when the chart is one day long.
        let previous = series.value(onOrBefore: day(marketTime).advanced(by: -1))
            ?? (meta.previousClose ?? meta.chartPreviousClose).map { $0 * factor }

        let assetClass = assetClass(meta.instrumentType)
        return Chart(
            symbol: meta.symbol, name: (meta.longName ?? meta.shortName).map { name($0, of: assetClass) },
            exchange: meta.fullExchangeName ?? meta.exchangeName, assetClass: assetClass, unit: meta.currency ?? currency,
            quote: Quote(
                price: price, currency: currency, previousClose: previous, time: Date(timeIntervalSince1970: marketTime), session: .regular),
            history: PriceHistory(
                currency: currency, closes: series,
                splits: (result.events?.splits ?? [:]).values.filter { $0.denominator > 0 }.map {
                    .init(day: day($0.date), ratio: $0.numerator / $0.denominator)
                }, fetched: now))
    }

    static func assetClass(_ type: String?) -> AssetClass? {
        switch type?.uppercased() {
        case "EQUITY": .stock
        case "ETF": .etf
        case "MUTUALFUND": .fund
        case "CRYPTOCURRENCY": .crypto
        default: nil
        }
    }

    /// Coins come as "Uniswap USD".
    private static func name(_ name: String, of assetClass: AssetClass?) -> String {
        assetClass == .crypto && name.hasSuffix(" USD") ? String(name.dropLast(4)) : name
    }

    // MARK: Search

    static func searchResults(from data: Data) throws -> [SearchResult] {
        struct Response: Decodable {
            struct Match: Decodable {
                var symbol: String?
                var longname: String?
                var shortname: String?
                var exchDisp: String?
                var exchange: String?
                var quoteType: String?
            }
            var quotes: [Match]?
        }
        return (try JSONDecoder().decode(Response.self, from: data).quotes ?? []).compactMap { match in
            guard let symbol = match.symbol, let assetClass = assetClass(match.quoteType) else { return nil }
            // Coins are followed in dollars and converted from there.
            if assetClass == .crypto, !symbol.hasSuffix("-USD") { return nil }
            return SearchResult(
                quoteSymbol: symbol, name: name(match.longname ?? match.shortname ?? symbol, of: assetClass),
                exchange: match.exchDisp ?? match.exchange ?? "", assetClass: assetClass)
        }
    }
}

/// Something that a search found.
public struct SearchResult: Identifiable, Hashable, Sendable {
    public var quoteSymbol: String
    public var name: String
    public var exchange: String
    public var assetClass: AssetClass

    public init(quoteSymbol: String, name: String, exchange: String, assetClass: AssetClass) {
        self.quoteSymbol = quoteSymbol
        self.name = name
        self.exchange = exchange
        self.assetClass = assetClass
    }

    public var id: String { quoteSymbol }

    /// The code people know: "VWCE" for "VWCE.DE" and "BTC" for "BTC-USD".
    public var symbol: String {
        if assetClass == .crypto { return CryptoDirectory.symbol(for: quoteSymbol) }
        return quoteSymbol.split(separator: ".").first.map(String.init) ?? quoteSymbol
    }
}

extension Instrument {
    /// A new investment that follows the price of a search result.
    public init(_ result: SearchResult) {
        self.init(
            assetClass: result.assetClass, symbol: result.symbol, name: result.name, currency: MarketClient.usualCurrency(of: result.quoteSymbol),
            quoteSymbol: result.quoteSymbol, exchange: result.exchange.isEmpty ? nil : result.exchange)
    }
}

public enum MarketError: Error, Equatable, Sendable {
    case unknownSymbol
    case noPrice
    case badResponse
    /// The service asks for a pause.
    case busy
    case offline
}

extension MarketError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unknownSymbol: "The price service does not know this symbol."
        case .noPrice: "The price service has no price for this."
        case .badResponse: "The price service sent something unexpected."
        case .busy: "The price service is busy. Folio tries again in a few minutes."
        case .offline: "There is no connection to the price service."
        }
    }
}

extension Float {
    /// The shortest decimal that stands for this number, so that 191.55 does not become 191.5500030517578.
    fileprivate var widened: Double { Double(description) ?? Double(self) }
}

extension Int64 {
    /// Protocol buffers store signed numbers so that small negatives stay short.
    fileprivate var zigZag: Int64 { Int64(bitPattern: UInt64(bitPattern: self) >> 1) ^ -(self & 1) }
}

/// Reads protocol buffer fields one by one, without knowing the message.
struct WireReader {
    enum Value: Equatable {
        case integer(Int64)
        case float(Float)
        case double(Double)
        case bytes([UInt8])
    }

    private let bytes: [UInt8]
    private var position = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    mutating func next() -> (number: Int, value: Value)? {
        guard position < bytes.count, let key = varint() else { return nil }
        let number = Int(key >> 3)
        switch key & 7 {
        case 0:
            guard let value = varint() else { return nil }
            return (number, .integer(Int64(bitPattern: value)))
        case 1:
            guard let raw = fixed(8) else { return nil }
            return (number, .double(Double(bitPattern: raw)))
        case 2:
            guard let length = varint(), length <= UInt64(bytes.count - position) else { return nil }
            defer { position += Int(length) }
            return (number, .bytes(Array(bytes[position..<position + Int(length)])))
        case 5:
            guard let raw = fixed(4) else { return nil }
            return (number, .float(Float(bitPattern: UInt32(raw))))
        default:
            return nil
        }
    }

    private mutating func varint() -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while position < bytes.count, shift < 64 {
            let byte = bytes[position]
            position += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        return nil
    }

    private mutating func fixed(_ count: Int) -> UInt64? {
        guard position + count <= bytes.count else { return nil }
        defer { position += count }
        return (0..<count).reduce(UInt64(0)) { $0 | UInt64(bytes[position + $1]) << UInt64(8 * $1) }
    }
}
