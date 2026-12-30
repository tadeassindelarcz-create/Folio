import Foundation
import Testing

@testable import FolioCore

/// Builds protocol buffer messages like the ones Yahoo streams.
private struct WireWriter {
    var data = Data()

    mutating func varint(_ value: UInt64) {
        var rest = value
        repeat {
            let byte = UInt8(rest & 0x7F)
            rest >>= 7
            data.append(rest == 0 ? byte : byte | 0x80)
        } while rest != 0
    }
    mutating func text(_ number: Int, _ text: String) {
        varint(UInt64(number << 3 | 2))
        varint(UInt64(text.utf8.count))
        data.append(contentsOf: text.utf8)
    }
    mutating func float(_ number: Int, _ value: Float) {
        varint(UInt64(number << 3 | 5))
        withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
    }
    mutating func integer(_ number: Int, _ value: Int) {
        varint(UInt64(number << 3))
        varint(UInt64(value))
    }
    mutating func signed(_ number: Int, _ value: Int64) {
        varint(UInt64(number << 3))
        varint(UInt64(bitPattern: value << 1 ^ value >> 63))
    }
}

func yahooMessage(
    _ symbol: String, _ price: Float, currency: String? = "USD", change: Float? = nil, session: Int = 1, time: Int64 = 1_760_000_000_000
) -> String {
    var writer = WireWriter()
    writer.text(1, symbol)
    writer.float(2, price)
    writer.signed(3, time)
    if let currency { writer.text(4, currency) }
    writer.text(5, "NMS")
    if session != 0 { writer.integer(7, session) }
    if let change { writer.float(12, change) }
    writer.signed(27, 2)
    return "{\"type\":\"pricing\",\"message\":\"\(writer.data.base64EncodedString())\"}"
}

@Suite struct YahooFeedTests {
    @Test func readsAStreamMessage() throws {
        let tick = try #require(YahooFeed.tick(from: yahooMessage("AAPL", 191.55, change: -1.25)))
        #expect(tick.symbol == "AAPL")
        #expect(tick.price == 191.55)
        #expect(tick.change == -1.25)
        #expect(tick.currency == "USD")
        #expect(tick.session == .regular)
        #expect(tick.time == Date(timeIntervalSince1970: 1_760_000_000))
    }

    @Test func aMissingSessionIsThePreMarket() {
        #expect(YahooFeed.tick(from: yahooMessage("AAPL", 190, session: 0))?.session == .pre)
        #expect(YahooFeed.tick(from: yahooMessage("AAPL", 190, session: 2))?.session == .post)
    }

    @Test(arguments: ["", "{}", "{\"message\":\"!!\"}", "{\"message\":\"CgRBQVBM\"}", "{\"message\":\"/////w==\"}"])
    func ignoresDamagedMessages(text: String) {
        #expect(YahooFeed.tick(from: text) == nil)
    }

    private func chart(
        type: String = "EQUITY", name: String = "Example Inc.", currency: String = "USD", times: [Int], closes: [String], price: Double,
        at time: Int, splits: String = "", offset: Int = 0
    ) -> Data {
        Data("""
            {"chart":{"result":[{"meta":{"currency":"\(currency)","symbol":"X","exchangeName":"NMS","fullExchangeName":"NasdaqGS",
            "instrumentType":"\(type)","regularMarketTime":\(time),"gmtoffset":\(offset),"regularMarketPrice":\(price),"longName":"\(name)",
            "chartPreviousClose":50},"timestamp":\(times),"events":{\(splits)},
            "indicators":{"quote":[{"close":[\(closes.joined(separator: ","))]}]}}],"error":null}}
            """.utf8)
    }

    private func stamp(_ day: Int, _ hour: Int = 14) -> Int { Int(at(2025, 1, day, hour, 30).timeIntervalSince1970) }

    @Test func readsAChart() throws {
        let data = chart(times: [stamp(2), stamp(3), stamp(6)], closes: ["100", "null", "104.5"], price: 105, at: stamp(6, 20))
        let chart = try YahooFeed.chart(from: data)
        #expect(chart.name == "Example Inc.")
        #expect(chart.assetClass == .stock)
        #expect(chart.quote.price == 105)
        #expect(chart.quote.previousClose == 100)
        #expect(chart.history.closes.days.map(\.civil.day) == [2, 6])
    }

    @Test func penceBecomePounds() throws {
        let chart = try YahooFeed.chart(from: chart(currency: "GBp", times: [stamp(2)], closes: ["4500"], price: 4600, at: stamp(3)))
        #expect(chart.quote.currency == "GBP")
        #expect(chart.quote.price == 46)
        #expect(chart.history.closes.last?.value == 45)
        #expect(chart.unit == "GBp")
    }

    @Test func readsSplits() throws {
        let split = "\"splits\":{\"1\":{\"date\":\(stamp(3)),\"numerator\":10,\"denominator\":1,\"splitRatio\":\"10:1\"}}"
        let chart = try YahooFeed.chart(from: chart(times: [stamp(2), stamp(3)], closes: ["10", "11"], price: 11, at: stamp(3), splits: split))
        #expect(chart.history.splits.map(\.ratio) == [10])
        #expect(chart.history.close(onOrBefore: Day(year: 2025, month: 1, day: 2)) == 100)
        #expect(chart.history.close(onOrBefore: Day(year: 2025, month: 1, day: 3)) == 11)
    }

    @Test func daysAreCountedAtTheExchange() throws {
        // Midnight UTC on the 6th is already nine in the morning in Tokyo.
        let chart = try YahooFeed.chart(from: chart(times: [stamp(5, 23)], closes: ["10"], price: 11, at: stamp(6, 5), offset: 32_400))
        #expect(chart.history.closes.days.map(\.civil.day) == [6])
    }

    @Test func theNameOfACoinIsWithoutTheCurrency() throws {
        func name(_ type: String, _ name: String) throws -> String? {
            try YahooFeed.chart(from: chart(type: type, name: name, times: [stamp(2)], closes: ["10"], price: 11, at: stamp(2))).name
        }
        #expect(try name("CRYPTOCURRENCY", "Highstreet USD") == "Highstreet")
        #expect(try name("ETF", "iShares MSCI World USD") == "iShares MSCI World USD")
    }

    @Test func reportsUnknownSymbols() {
        let data = Data(#"{"chart":{"result":null,"error":{"code":"Not Found","description":"No data found"}}}"#.utf8)
        #expect(throws: MarketError.unknownSymbol) { try YahooFeed.chart(from: data) }
    }

    @Test func readsSearchResults() throws {
        let data = Data("""
            {"quotes":[{"exchange":"GER","shortname":"VANGUARD FTSE ALL-WORLD","quoteType":"ETF","symbol":"VWCE.DE","longname":"Vanguard FTSE All-World UCITS ETF","exchDisp":"XETRA"},
            {"quoteType":"FUTURE","symbol":"ES=F"},{"name":"A company page"},{"quoteType":"CRYPTOCURRENCY","symbol":"UNI7083-USD","shortname":"Uniswap USD"}]}
            """.utf8)
        let results = try YahooFeed.searchResults(from: data)
        #expect(results.map(\.symbol) == ["VWCE", "UNI"])
        #expect(results.map(\.assetClass) == [.etf, .crypto])
        #expect(results[0].exchange == "XETRA")
        #expect(results[1].name == "Uniswap")

        let fund = Instrument(results[0])
        #expect(fund.name == "Vanguard FTSE All-World UCITS ETF")
        #expect([fund.symbol, fund.currency, fund.quoteSymbol, fund.exchange] == ["VWCE", "EUR", "VWCE.DE", "XETRA"])
    }

    @Test(arguments: [("AAPL", "USD"), ("BTC-USD", "USD"), ("BRK-B", "USD"), ("ASML.AS", "EUR"), ("VOD.L", "GBP"), ("CEZ.PR", "CZK"), ("X.NOWHERE", "USD")])
    func guessesTheCurrencyOfAListing(symbol: String, currency: String) {
        #expect(MarketClient.usualCurrency(of: symbol) == currency)
    }
}

@Suite struct KrakenFeedTests {
    @Test func readsATicker() {
        let text = """
            {"channel":"ticker","type":"update","data":[{"symbol":"BTC/USD","bid":99999.9,"ask":100000.1,"last":100000.0,"volume":1.5,"change":-2000.0,"change_pct":-1.96}]}
            """
        let now = Date()
        #expect(
            KrakenFeed.messages(from: text, now: now)
                == [.quote(symbol: "BTC/USD", Quote(price: 100_000, currency: "USD", previousClose: 102_000, time: now, session: .regular))])
    }

    @Test(arguments: [("110", "112", 110.0), ("90", "95", 95), ("99", "101", 100), ("0", "95", 100), ("null", "null", 100)])
    func anOldTradeGivesWayToCurrentOffers(bid: String, ask: String, price: Double) {
        let text = #"{"channel":"ticker","data":[{"symbol":"SC/USD","bid":\#(bid),"ask":\#(ask),"last":100.0}]}"#
        guard case .quote(_, let quote) = KrakenFeed.messages(from: text).first else { Issue.record("no price"); return }
        #expect(quote.price == price)
    }

    @Test func otherMessagesAreHarmless() {
        #expect(KrakenFeed.messages(from: #"{"channel":"heartbeat"}"#).isEmpty)
        #expect(KrakenFeed.messages(from: #"{"channel":"status","data":[{"system":"online"}],"type":"update"}"#).isEmpty)
        #expect(
            KrakenFeed.messages(from: #"{"error":"Currency pair not supported ABC/USD","method":"subscribe","success":false,"symbol":"ABC/USD"}"#)
                == [.rejected(symbol: "ABC/USD")])
        #expect(KrakenFeed.messages(from: "nonsense") == [.other])
    }
}

@Suite struct CentralBankTests {
    @Test func readsTheHistory() throws {
        let text = "Date,USD,CZK,HRK,\n2025-01-03,1.0299,25.17,N/A,\n2025-01-02,1.0321,25.21,N/A,\n"
        let rates = try CentralBankRates.history(fromArchive: archive([("eurofxref-hist.csv", text)]))
        #expect(rates.keys.sorted() == ["CZK", "USD"])
        #expect(rates["USD"]?.value(onOrBefore: Day(year: 2025, month: 1, day: 2)) == 1.0321)
        #expect(rates["USD"]?.last?.value == 1.0299)
    }

    @Test func aCurrencyListedTwiceDoesNoHarm() throws {
        let rates = try CentralBankRates.history(fromCSV: "Date,USD,CZK,CZK,\n2025-01-03,1.0299,25.17,99,\n")
        #expect(rates["CZK"]?.last?.value == 25.17)
    }

    @Test func readsTheRecentDays() throws {
        let rates = try CentralBankRates.recent(fromXML: Data("""
            <?xml version="1.0" encoding="UTF-8"?><gesmes:Envelope xmlns:gesmes="http://www.gesmes.org/xml/2002-08-01" xmlns="http://www.ecb.int/vocabulary/2002-08-01/eurofxref">
            <Cube><Cube time="2025-01-03"><Cube currency="USD" rate="1.0299"/><Cube currency="CZK" rate="25.17"/></Cube>
            <Cube time="2025-01-02"><Cube currency="USD" rate="1.0321"/></Cube></Cube></gesmes:Envelope>
            """.utf8))
        #expect(rates["USD"]?.days.count == 2)
        #expect(rates["CZK"]?.last?.value == 25.17)
    }

    @Test func convertsThroughTheEuro() throws {
        var table = RateTable()
        table.merge(daily: ["USD": DaySeries([(Day(index: 1), 1.25)]), "CZK": DaySeries([(Day(index: 1), 25)])])
        let converter = Converter(rates: table, prices: PriceBook())
        #expect(close(converter.rate(from: "USD", to: "CZK"), 20))
        #expect(close(converter.rate(from: "USDT", to: "EUR"), 0.8))
        #expect(converter.rate(from: "GEL", to: "EUR") == nil)
        #expect(converter.rate(from: "GEL", to: "GEL") == 1)
    }

    @Test func knowsWhetherTheFullHistoryIsThere() {
        let day = Day(year: 2025, month: 1, day: 3)
        var table = RateTable()
        table.merge(daily: ["USD": DaySeries([(Day(year: 2015, month: 1, day: 2), 1.2), (day, 1.03)])])
        #expect(table.lastBankDay == nil)
        table.merge(daily: ["USD": DaySeries([(Day(year: 1999, month: 1, day: 4), 1.18)])])
        #expect(table.lastBankDay == day)
    }
}

// MARK: - Engine

/// Plays the part of the price services.
final class FakeNetwork: MarketTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(part: String, result: Result<Data, MarketError>)] = []
    private var requests: [String] = []
    private var sockets: [FakeSocket] = []
    var refusesSockets = false

    /// The newest answer that fits an address is the one it gets.
    func answer(_ part: String, _ result: Result<String, MarketError>) {
        lock.withLock { answers.append((part, result.map { Data($0.utf8) })) }
    }
    func answer(_ part: String, _ data: Data) { lock.withLock { answers.append((part, .success(data))) } }
    func quote(_ symbol: String, _ price: Double, currency: String = "USD", type: String = "EQUITY") {
        answer("/chart/\(symbol)?", .success("""
            {"chart":{"result":[{"meta":{"currency":"\(currency)","symbol":"\(symbol)","instrumentType":"\(type)","regularMarketPrice":\(price),"regularMarketTime":1760000000},
            "timestamp":[1759900000,1760000000],"indicators":{"quote":[{"close":[\(price - 1),\(price)]}]}}]}}
            """))
    }
    var asked: [String] { lock.withLock { requests } }
    var opened: [FakeSocket] { lock.withLock { sockets } }

    func get(_ url: URL) async throws -> Data {
        try lock.withLock {
            requests.append(url.absoluteString)
            let match = answers.last { url.absoluteString.contains($0.part) }?.result
            return try (match ?? .failure(.unknownSymbol)).get()
        }
    }
    func open(_ url: URL) -> any MarketSocket {
        lock.withLock {
            let socket = FakeSocket(host: url.host ?? "", isBroken: refusesSockets)
            sockets.append(socket)
            return socket
        }
    }
}

final class FakeSocket: MarketSocket, @unchecked Sendable {
    let host: String
    private let isBroken: Bool
    private let messages: AsyncStream<String>
    private let input: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var written: [String] = []

    init(host: String, isBroken: Bool) {
        self.host = host
        self.isBroken = isBroken
        (messages, input) = AsyncStream.makeStream(of: String.self)
    }
    var sent: [String] { lock.withLock { written } }
    func push(_ text: String) { input.yield(text) }
    func send(_ text: String) async throws {
        if isBroken { throw MarketError.offline }
        lock.withLock { written.append(text) }
    }
    func receive() async throws -> String {
        for await message in messages { return message }
        throw MarketError.offline
    }
    func close() { input.finish() }
}

extension MarketEngine.Timing {
    static var quick: MarketEngine.Timing {
        var timing = MarketEngine.Timing()
        timing.heartbeat = .milliseconds(30)
        timing.bundle = .milliseconds(5)
        timing.retry = .milliseconds(10)
        timing.longestRetry = .milliseconds(40)
        timing.check = .milliseconds(20)
        return timing
    }
}

/// Waits until something has happened, for at most a few seconds.
func eventually(_ what: Comment, isolation: isolated (any Actor)? = #isolation, _ check: () async throws -> Bool) async throws {
    for _ in 0..<600 {
        if try await check() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Never happened: \(what)")
}

/// Collects what the engine reports.
private actor Listener {
    var quotes: [String: Quote] = [:]
    var histories: [String: PriceHistory] = [:]
    var rates: [String: Double] = [:]
    var daily: [String: DaySeries] = [:]
    var unknown: Set<String> = []
    var statuses: [MarketEngine.Status] = []

    func hasRatesAndQuotes(_ count: Int) -> Bool { quotes.count == count && rates["USD"] != nil }

    func follow(_ engine: MarketEngine) async {
        for await event in engine.events {
            switch event {
            case .quotes(let new): quotes.merge(new) { $1 }
            case .listing(let symbol, let listing): histories[symbol] = listing.history
            case .dailyRates(let new): daily.merge(new) { $1 }
            case .liveRates(let new): rates.merge(new) { $1 }
            case .unknown(let symbol): unknown.insert(symbol)
            case .status(let status): statuses.append(status)
            }
        }
    }
}

@Suite struct MarketEngineTests {
    private func demand(live: Set<String>, history: [String: Day] = [:]) -> MarketDemand {
        var demand = MarketDemand()
        demand.live = live
        demand.history = history
        demand.currencies = ["USD"]
        return demand
    }

    private func start(_ network: FakeNetwork, _ demand: MarketDemand, timing: MarketEngine.Timing = .quick) async -> (MarketEngine, Listener) {
        network.answer("eurofxref-hist", .failure(.badResponse))
        let engine = MarketEngine(client: MarketClient(transport: network, spacing: .zero), timing: timing)
        let listener = Listener()
        Task { await listener.follow(engine) }
        await engine.update(demand)
        return (engine, listener)
    }

    @Test func streamsPrices() async throws {
        let network = FakeNetwork()
        let (engine, listener) = await start(network, demand(live: ["AAPL", "BTC-USD"]))
        try await eventually("both streams open") { network.opened.count == 2 && network.opened.allSatisfy { !$0.sent.isEmpty } }
        let yahoo = try #require(network.opened.first { $0.host.contains("yahoo") })
        let kraken = try #require(network.opened.first { $0.host.contains("kraken") })
        #expect(yahoo.sent[0] == #"{"subscribe":["AAPL","BTC-USD","EURUSD=X"]}"#)
        #expect(kraken.sent[0].contains(#""symbol":["BTC/USD"]"#))

        yahoo.push(yahooMessage("AAPL", 200, change: 5))
        yahoo.push(yahooMessage("EURUSD=X", 1.1))
        kraken.push(#"{"channel":"ticker","data":[{"symbol":"BTC/USD","last":100000.0,"change":1000.0}]}"#)
        try await eventually("prices arrive") { await listener.hasRatesAndQuotes(2) }
        #expect(await listener.quotes["AAPL"]?.previousClose == 195)
        #expect(await listener.quotes["BTC-USD"]?.previousClose == 99_000)
        #expect(await listener.rates["USD"] == 1.1)
        #expect(await listener.statuses.last == .live)

        // Kraken has just spoken, so a slower price for the same coin is ignored. So are trades after hours.
        yahoo.push(yahooMessage("BTC-USD", 90000))
        yahoo.push(yahooMessage("AAPL", 210, session: 2))
        yahoo.push(yahooMessage("AAPL", 201, change: 6))
        try await eventually("the next price arrives") { await listener.quotes["AAPL"]?.price == 201 }
        #expect(await listener.quotes["BTC-USD"]?.price == 100_000)
        try await eventually("the subscription is repeated") { yahoo.sent.count > 1 }
        await engine.stop()
    }

    @Test func reconnectsAfterALostConnection() async throws {
        let network = FakeNetwork()
        let (engine, listener) = await start(network, demand(live: ["AAPL"]))
        try await eventually("the stream opens") { network.opened.first?.sent.isEmpty == false }
        network.opened[0].push(yahooMessage("AAPL", 200))
        try await eventually("a price arrives") { await listener.quotes["AAPL"]?.price == 200 }
        network.opened[0].close()
        try await eventually("a second stream opens") { network.opened.count >= 2 && !network.opened[1].sent.isEmpty }
        network.opened[1].push(yahooMessage("AAPL", 201))
        try await eventually("prices go on") { await listener.quotes["AAPL"]?.price == 201 }
        await engine.stop()
    }

    @Test func asksOneByOneWithoutAStream() async throws {
        let network = FakeNetwork()
        network.refusesSockets = true
        network.quote("AAPL", 200)
        let (engine, listener) = await start(network, demand(live: ["AAPL", "NOPE"], history: ["AAPL": Day(year: 2025, month: 1, day: 1)]))
        try await eventually("the price is requested") { await listener.quotes["AAPL"]?.price == 200 }
        try await eventually("the history is requested") { await listener.histories["AAPL"]?.closes.days.count == 2 }
        try await eventually("the unknown symbol is reported") { await listener.unknown == ["NOPE"] }
        #expect(await listener.quotes["AAPL"]?.previousClose == 199)
        #expect(await listener.statuses.contains(.polling))
        await engine.stop()
    }

    @Test func yahooStandsInForTheCentralBank() async throws {
        let network = FakeNetwork()
        network.quote("EURUSD=X", 1.2, type: "CURRENCY")
        let (engine, listener) = await start(network, demand(live: []))
        try await eventually("Yahoo's rate arrives") { await listener.daily["USD"]?.last?.value == 1.2 }
        await engine.stop()
    }

    @Test func aRareCurrencyThatIsAddedLaterIsLoadedAtOnce() async throws {
        let network = FakeNetwork()
        network.quote("EURUAH=X", 48, type: "CURRENCY")
        network.answer("eurofxref-hist", archive([("eurofxref-hist.csv", "Date,USD,CZK,\n2025-01-03,1.03,25.17,\n1999-01-04,1.18,35.1,\n")]))
        let engine = MarketEngine(client: MarketClient(transport: network, spacing: .zero), timing: .quick)
        let listener = Listener()
        Task { await listener.follow(engine) }
        var demand = demand(live: [])
        await engine.update(demand)
        try await eventually("the bank answers") { await listener.daily["USD"]?.days.count == 2 }
        demand.currencies.insert("UAH")
        await engine.update(demand)
        try await eventually("the new currency arrives") { await listener.daily["UAH"]?.last?.value == 48 }
        #expect(network.asked.count { $0.contains("eurofxref") } == 1)
        #expect(!network.asked.contains { $0.contains("EURUSD") })
        await engine.stop()
    }

    @Test func aBusyServiceIsLeftAlone() async throws {
        let network = FakeNetwork()
        network.refusesSockets = true
        network.answer("/chart/", .failure(.busy))
        let (engine, listener) = await start(network, demand(live: ["AAPL", "MSFT", "KO"]))
        try await eventually("the pause is reported") {
            await listener.statuses.contains { if case .busy = $0 { true } else { false } }
        }
        let count = network.asked.count
        try await Task.sleep(for: .milliseconds(150))
        #expect(network.asked.count == count)
        await engine.stop()
    }

    @Test func savedHistoriesAreNotLoadedAgain() async throws {
        let network = FakeNetwork()
        network.quote("AAPL", 200)
        network.quote("MSFT", 400)
        network.answer("eurofxref-hist", .failure(.badResponse))
        let first = Day(year: 2025, month: 1, day: 1)
        var prices = PriceBook()
        prices.histories["AAPL"] = PriceHistory(currency: "USD", closes: DaySeries([(first, 100)]), fetched: Date())
        let engine = MarketEngine(client: MarketClient(transport: network, spacing: .zero), timing: .quick)
        let listener = Listener()
        Task { await listener.follow(engine) }
        await engine.seed(prices: prices, rates: RateTable())
        await engine.update(demand(live: [], history: ["AAPL": first, "MSFT": first]))
        try await eventually("the missing one is loaded") { await listener.histories["MSFT"] != nil }
        #expect(await listener.histories["AAPL"] == nil)
        #expect(!network.asked.contains { $0.contains("/chart/AAPL") })
        await engine.stop()
    }
}

@Suite struct ResolverTests {
    private func trade(_ instrument: Instrument, _ price: String) -> Transaction {
        Transaction(
            accountID: UUID(), instrumentID: instrument.id, kind: .buy, date: Date(timeIntervalSince1970: 1_760_000_000), quantity: 1,
            price: d(price), priceCurrency: instrument.currency, currency: instrument.currency)
    }

    @Test func findsAnIsinInTheRightCurrency() async throws {
        let network = FakeNetwork()
        network.answer("search?q=IE00B4L5Y983", .success(#"{"quotes":[{"symbol":"SWDA.L","quoteType":"ETF"},{"symbol":"EUNL.DE","quoteType":"ETF"}]}"#))
        network.quote("SWDA.L", 110, currency: "USD")
        network.quote("EUNL.DE", 100, currency: "EUR")
        let instrument = Instrument(assetClass: .etf, symbol: "", name: "World", isin: "IE00B4L5Y983", currency: "EUR")
        let listing = try await MarketClient(transport: network, spacing: .zero).resolve(instrument, trades: [trade(instrument, "101")])
        #expect(listing?.symbol == "EUNL.DE")
    }

    @Test func anotherCurrencyIsBetterThanNothing() async throws {
        let network = FakeNetwork()
        network.answer("search?q=IE00B4L5Y983", .success(#"{"quotes":[{"symbol":"SWDA.L","quoteType":"ETF"}]}"#))
        network.quote("SWDA.L", 110, currency: "USD")
        let instrument = Instrument(assetClass: .etf, symbol: "", name: "World", isin: "IE00B4L5Y983", currency: "EUR")
        #expect(try await MarketClient(transport: network, spacing: .zero).resolve(instrument, trades: [trade(instrument, "101")])?.symbol == "SWDA.L")
    }

    @Test func aTickerWithTheWrongPriceIsNotAccepted() async throws {
        let network = FakeNetwork()
        network.answer("search?q=ABC", .success(#"{"quotes":[{"symbol":"ABC.DE","quoteType":"EQUITY"},{"symbol":"ABC.PA","quoteType":"EQUITY"}]}"#))
        network.quote("ABC.DE", 9, currency: "EUR")
        network.quote("ABC.PA", 100, currency: "EUR")
        let instrument = Instrument(assetClass: .stock, symbol: "ABC", name: "ABC", currency: "EUR")
        #expect(try await MarketClient(transport: network, spacing: .zero).resolve(instrument, trades: [trade(instrument, "101")])?.symbol == "ABC.PA")
    }

    @Test func aTickerInAnotherCurrencyHasToCostTheSame() async throws {
        let network = FakeNetwork()
        network.answer("search?q=ABC", .success(#"{"quotes":[{"symbol":"ABC.L","quoteType":"EQUITY"},{"symbol":"ABC","quoteType":"EQUITY"}]}"#))
        network.quote("ABC.L", 40, currency: "GBP")
        network.quote("ABC", 120)
        let instrument = Instrument(assetClass: .stock, symbol: "ABC", name: "ABC", currency: "EUR")
        let client = MarketClient(transport: network, spacing: .zero)
        // Without exchange rates nothing can be compared.
        #expect(try await client.resolve(instrument, trades: [trade(instrument, "101")]) == nil)

        var rates = RateTable()
        rates.merge(daily: ["USD": DaySeries([(Day(year: 2025, month: 10, day: 1), 1.2)]), "GBP": DaySeries([(Day(year: 2025, month: 10, day: 1), 0.8)])])
        #expect(try await client.resolve(instrument, trades: [trade(instrument, "101")], rates: rates)?.symbol == "ABC")
        #expect(try await client.resolve(instrument, trades: [trade(instrument, "150")], rates: rates) == nil)
        #expect(try await client.resolve(instrument, trades: [], rates: rates) == nil)

        // The rate is asked for when it is not there yet.
        network.quote("EURUSD=X", 1.2, type: "CURRENCY")
        #expect(try await client.resolve(instrument, trades: [trade(instrument, "101")])?.symbol == "ABC")
    }

    @Test func oldTradesOnTodaysScaleAreRecognised() async throws {
        let network = FakeNetwork()
        network.answer("/chart/ABC?", .success("""
            {"chart":{"result":[{"meta":{"currency":"USD","symbol":"ABC","instrumentType":"EQUITY","regularMarketPrice":100,"regularMarketTime":1770000000},
            "timestamp":[1759900000,1770000000],"events":{"splits":{"a":{"date":1765000000,"numerator":10,"denominator":1}}},"indicators":{"quote":[{"close":[100,100]}]}}]}}
            """))
        network.answer("search?q=ABC", .success(#"{"quotes":[]}"#))
        let instrument = Instrument(assetClass: .stock, symbol: "ABC", name: "ABC", currency: "USD")
        let client = MarketClient(transport: network, spacing: .zero)
        #expect(try await client.resolve(instrument, trades: [trade(instrument, "1010")]) != nil)
        #expect(try await client.resolve(instrument, trades: [trade(instrument, "101")]) != nil)
        #expect(try await client.resolve(instrument, trades: [trade(instrument, "400")]) == nil)
    }

    @Test func aCoinIsNeverTakenForAShare() async throws {
        let network = FakeNetwork()
        network.quote("ABC", 100)
        network.quote("ABC31337-USD", 0.01, type: "CRYPTOCURRENCY")
        network.quote("ABC20111-USD", 102, type: "CRYPTOCURRENCY")
        network.answer("search?q=ABC", .success("""
            {"quotes":[{"symbol":"ABC","quoteType":"EQUITY"},{"symbol":"ABCD-USD","quoteType":"CRYPTOCURRENCY"},
            {"symbol":"ABC31337-USD","quoteType":"CRYPTOCURRENCY"},{"symbol":"ABC20111-USD","quoteType":"CRYPTOCURRENCY"}]}
            """))
        let instrument = Instrument(assetClass: .crypto, symbol: "ABC", name: "ABC", currency: "USD")
        #expect(try await MarketClient(transport: network, spacing: .zero).resolve(instrument, trades: [trade(instrument, "101")])?.symbol == "ABC20111-USD")
        #expect(!network.asked.contains { $0.contains("/chart/ABC?") })
    }

    @Test func aFundCanBeFoundByNameWhenThePriceIsRight() async throws {
        let network = FakeNetwork()
        network.answer("search?q=FR0010148981", .success(#"{"quotes":[]}"#))
        network.answer("search?q=Global%20Fund", .success(#"{"quotes":[{"symbol":"0P01.F","quoteType":"MUTUALFUND"},{"symbol":"0P02.F","quoteType":"MUTUALFUND"}]}"#))
        network.quote("0P01.F", 120, currency: "EUR", type: "MUTUALFUND")
        network.quote("0P02.F", 100, currency: "EUR", type: "MUTUALFUND")
        let instrument = Instrument(assetClass: .fund, symbol: "", name: "Global Fund", isin: "FR0010148981", currency: "EUR")
        let client = MarketClient(transport: network, spacing: .zero)
        #expect(try await client.resolve(instrument, trades: [trade(instrument, "101")])?.symbol == "0P02.F")
        // Other share classes have the same name, so without a price it would be a guess.
        #expect(try await client.resolve(instrument, trades: []) == nil)
    }

    @Test func givesUpWhenNothingFits() async throws {
        let network = FakeNetwork()
        network.answer("search?q=ABC", .success(#"{"quotes":[]}"#))
        let instrument = Instrument(assetClass: .stock, symbol: "ABC", name: "ABC", currency: "EUR")
        #expect(try await MarketClient(transport: network, spacing: .zero).resolve(instrument, trades: []) == nil)
    }
}

@Suite struct CoinTests {
    @Test func codesAndTickersFitTogether() {
        #expect(CryptoDirectory.quoteSymbol(for: "uni") == "UNI7083-USD")
        #expect(CryptoDirectory.quoteSymbol(for: "NEWCOIN") == "NEWCOIN-USD")
        #expect(CryptoDirectory.symbol(for: "UNI7083-USD") == "UNI")
        #expect(CryptoDirectory.symbol(for: "NEWCOIN31337-USD") == "NEWCOIN")
        #expect(CryptoDirectory.symbol(for: "USD136148-USD") == "USD1")
        #expect(CryptoDirectory.symbol(for: "API3-USD") == "API3")
        #expect(CryptoDirectory.symbol(for: "1INCH-USD") == "1INCH")
        // What was MATIC is POL now, one for one.
        #expect(CryptoDirectory.quoteSymbol(for: "MATIC") == CryptoDirectory.quoteSymbol(for: "POL"))
        #expect(CryptoDirectory.symbol(for: CryptoDirectory.quoteSymbol(for: "MATIC")) == "POL")
        #expect(Set(CryptoDirectory.coins.map(\.symbol)).count == CryptoDirectory.coins.count)
    }

    @Test func krakenIsOnlyAskedForCoinsItNamesTheSame() {
        #expect(KrakenFeed.pair(for: "BTC-USD") == "BTC/USD")
        #expect(KrakenFeed.pair(for: "UNI7083-USD") == "UNI/USD")
        #expect(KrakenFeed.pair(for: CryptoDirectory.quoteSymbol(for: "LUNA")) == nil)
        #expect(KrakenFeed.pair(for: "NEWCOIN-USD") == nil)
        #expect(KrakenFeed.pair(for: "AAPL") == nil)
    }

    @Test func dollarCoinsAreMoney() {
        for code in ["USDT", "USDC", "USD1", "USDS", "USDG", "EURC"] { #expect(Currency.isCashLike(code)) }
    }
}

@Suite struct MarketDemandTests {
    @Test func asksForWhatIsHeldAndForOldHoldingsOnlyTheHistory() throws {
        var world = World()
        world.add(.buy, world.fund, day: 3, "1", amount: "100")
        world.add(.buy, world.share, day: 5, "1", amount: "100", currency: "USD")
        world.add(.sell, world.share, day: 9, "1", amount: "100", currency: "USD")
        world.add(.buy, world.coin, day: 7, "1", amount: "20", currency: "ETH", in: world.wallet)
        let demand = MarketDemand(library: world.library, positions: world.ledger, baseCurrency: "CZK")
        #expect(demand.live == ["FUND.DE", "BTC-USD"])
        #expect(demand.history == [
            "FUND.DE": World.start.advanced(by: 3), "SHRE": World.start.advanced(by: 5), "BTC-USD": World.start.advanced(by: 7),
            "ETH-USD": World.start.advanced(by: 7),
        ])
        #expect(demand.currencies == ["USD", "CZK"])
    }
}
