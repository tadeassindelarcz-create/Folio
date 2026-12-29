import Foundation

/// Keeps prices and exchange rates current.
///
/// Coins come from Kraken's stream and everything else from Yahoo's. Both push a message for each new
/// price. When a stream is down, or has nothing for a symbol, prices are asked for one by one instead.
public actor MarketEngine {
    public enum Event: Sendable {
        case quotes([String: Quote])
        /// Daily prices for a symbol, with its name and what kind of thing it is.
        case listing(String, MarketClient.Listing)
        case dailyRates([String: DaySeries])
        case liveRates([String: Double])
        /// The price service does not know this symbol.
        case unknown(String)
        case status(Status)
    }

    public enum Status: Equatable, Sendable {
        case idle
        case connecting
        case live
        /// No stream, but single requests get through.
        case polling
        case offline
        case busy(until: Date)
    }

    public struct Timing: Sendable {
        public var heartbeat: Duration = .seconds(15)
        /// Prices are passed on in bundles, so that a busy market does not redraw the window all the time.
        public var bundle: Duration = .milliseconds(400)
        public var retry: Duration = .seconds(2)
        public var longestRetry: Duration = .seconds(60)
        public var check: Duration = .seconds(30)
        public var pollWithoutStream: TimeInterval = 120
        public var pollWithStream: TimeInterval = 1800
        public var pauseWhenBusy: TimeInterval = 300

        public init() {}
    }

    public nonisolated let events: AsyncStream<Event>
    private let output: AsyncStream<Event>.Continuation
    private let client: MarketClient
    private let timing: Timing

    private var demand = MarketDemand()
    private var latest: [String: Quote] = [:]
    private var histories: [String: (from: Day, fetched: Date)] = [:]
    /// How the feed counts each symbol, such as "GBp" for pence.
    private var units: [String: String] = [:]
    private var unknown: Set<String> = []
    /// When the daily rates of each currency were loaded, whoever they came from.
    private var ratesFetched: [String: Date] = [:]
    private var bankAnswered: Date?
    private var lastRateDay: Day?

    private var streams: [Stream: Task<Void, Never>] = [:]
    private var sockets: [Stream: any MarketSocket] = [:]
    private var connected: Set<Stream> = []
    private var worker: Task<Void, Never>?
    private var pending: [String: Quote] = [:]
    private var pendingRates: [String: Double] = [:]
    private var flush: Task<Void, Never>?
    private var lastAsked: [String: Date] = [:]
    private var lastTick: [String: Date] = [:]
    private var busyUntil: Date?
    private var lastFailed = false
    private var status = Status.idle

    private enum Stream: Hashable { case yahoo, kraken }

    public init(client: MarketClient = MarketClient(), timing: Timing = Timing()) {
        self.client = client
        self.timing = timing
        (events, output) = AsyncStream.makeStream(of: Event.self)
    }

    // MARK: Control

    /// Hands over prices saved earlier, so that only what is missing is asked for.
    public func seed(prices: PriceBook, rates: RateTable) {
        latest = prices.quotes
        histories = prices.histories.compactMapValues { history in history.closes.first.map { ($0.day, history.fetched) } }
        lastRateDay = rates.lastBankDay
    }

    public func update(_ new: MarketDemand) {
        guard new != demand else { return }
        let needsNewStreams = new.live != demand.live || new.currencies != demand.currencies
        demand = new
        if needsNewStreams { restartStreams() }
        restartWorker()
    }

    /// Asks for everything again, for instance after the Mac wakes up.
    public func refresh() {
        lastAsked = [:]
        unknown = []
        busyUntil = nil
        restartStreams()
        restartWorker()
    }

    public func stop() {
        streams.values.forEach { $0.cancel() }
        sockets.values.forEach { $0.close() }
        streams = [:]
        sockets = [:]
        connected = []
        worker?.cancel()
        worker = nil
        report()
    }

    // MARK: Streams

    private var coins: [String: String] {
        // "BTC/USD" to "BTC-USD"
        Dictionary(
            demand.live.filter { $0.hasSuffix("-USD") }.map { symbol in
                let coin = CryptoDirectory.coins.first { $0.quoteSymbol == symbol }?.symbol ?? String(symbol.dropLast(4))
                return (KrakenFeed.pair(for: coin), symbol)
            }, uniquingKeysWith: { first, _ in first })
    }

    private func restartStreams() {
        streams.values.forEach { $0.cancel() }
        sockets.values.forEach { $0.close() }
        streams = [:]
        sockets = [:]
        connected = []
        if !demand.live.isEmpty || !demand.currencies.isEmpty { streams[.yahoo] = Task { await run(.yahoo) } }
        if !coins.isEmpty { streams[.kraken] = Task { await run(.kraken) } }
        report()
    }

    /// Stays connected until cancelled, waiting longer after each failure.
    private func run(_ stream: Stream) async {
        var wait = timing.retry
        while !Task.isCancelled {
            let received = await listen(to: stream)
            if Task.isCancelled { return }
            connected.remove(stream)
            sockets[stream] = nil
            report()
            if received { wait = timing.retry }
            try? await Task.sleep(for: wait)
            wait = min(wait * 2, timing.longestRetry)
        }
    }

    /// Returns true when the connection worked for a while before it ended.
    private func listen(to stream: Stream) async -> Bool {
        let address = stream == .yahoo ? "wss://streamer.finance.yahoo.com/?version=2" : "wss://ws.kraken.com/v2"
        guard let url = URL(string: address) else { return false }
        let socket = client.transport.open(url)
        sockets[stream] = socket
        defer { socket.close() }

        let hello = stream == .yahoo
            ? YahooFeed.subscription(Array(demand.live) + demand.currencies.map { "EUR\($0)=X" }) : KrakenFeed.subscription(Array(coins.keys))
        do { try await socket.send(hello) } catch { return false }
        guard !Task.isCancelled else { return false }
        connected.insert(stream)
        report()

        // Yahoo forgets a subscription that is not repeated. For Kraken it keeps the line open.
        let beat = stream == .yahoo ? hello : #"{"method":"ping"}"#
        let heartbeat = Task { [timing] in
            while !Task.isCancelled {
                try? await Task.sleep(for: timing.heartbeat)
                guard !Task.isCancelled else { return }
                do { try await socket.send(beat) } catch {
                    socket.close()
                    return
                }
            }
        }
        defer { heartbeat.cancel() }

        var received = false
        while !Task.isCancelled {
            guard let text = try? await socket.receive() else { return received }
            received = true
            handle(text, from: stream)
        }
        return received
    }

    private func handle(_ text: String, from stream: Stream) {
        let now = Date()
        switch stream {
        case .kraken:
            let names = coins
            for case .quote(let pair, let quote) in KrakenFeed.messages(from: text, now: now) {
                guard let symbol = names[pair] else { continue }
                lastTick[symbol] = now
                accept(quote, for: symbol)
            }
        case .yahoo:
            guard let tick = YahooFeed.tick(from: text) else { return }
            if tick.symbol.hasPrefix("EUR"), tick.symbol.hasSuffix("=X") {
                pendingRates[String(tick.symbol.dropFirst(3).dropLast(2))] = tick.price
                scheduleFlush()
                return
            }
            guard demand.live.contains(tick.symbol) else { return }
            let isCoin = tick.symbol.hasSuffix("-USD")
            // Kraken is quicker for coins, so Yahoo only fills in when Kraken is silent.
            if isCoin, let last = lastTick[tick.symbol], now.timeIntervalSince(last) < 60 { return }
            // Trades outside opening hours are few and jumpy, and brokers do not count them either.
            guard isCoin || tick.session == .regular else { return }

            guard let unit = (tick.currency ?? units[tick.symbol]).map(Currency.normalize) else { return }
            let scale = unit.scale.doubleValue
            let previous = tick.previousClose.flatMap { $0 > 0 ? $0 : nil } ?? tick.change.map { tick.price - $0 }
            if !isCoin { lastTick[tick.symbol] = now }
            accept(
                Quote(
                    price: tick.price * scale, currency: unit.code, previousClose: previous.map { $0 * scale } ?? latest[tick.symbol]?.previousClose,
                    time: tick.time ?? now, session: .regular), for: tick.symbol)
        }
    }

    private func accept(_ quote: Quote, for symbol: String) {
        latest[symbol] = quote
        pending[symbol] = quote
        scheduleFlush()
    }

    private func scheduleFlush() {
        guard flush == nil else { return }
        flush = Task {
            try? await Task.sleep(for: timing.bundle)
            if !pending.isEmpty { output.yield(.quotes(pending)) }
            if !pendingRates.isEmpty { output.yield(.liveRates(pendingRates)) }
            pending = [:]
            pendingRates = [:]
            flush = nil
        }
    }

    // MARK: Single requests

    private func restartWorker() {
        worker?.cancel()
        worker = Task {
            while !Task.isCancelled {
                await loadRates()
                await loadHistories()
                await pollQuotes()
                try? await Task.sleep(for: timing.check)
            }
        }
    }

    private func loadRates() async {
        let now = Date()
        func isRecent(_ date: Date?, _ hours: Double) -> Bool { date.map { now.timeIntervalSince($0) < hours * 3600 } ?? false }

        if !demand.currencies.isEmpty, !isRecent(bankAnswered, 6), !isRecent(lastAsked["rates"], timing.pollWithoutStream / 3600) {
            lastAsked["rates"] = now
            let hasHistory = lastRateDay.map { $0.distance(to: Day(now)) < 80 } ?? false
            if let rates = await attempt({ try await self.client.dailyRates(full: !hasHistory) }) {
                bankAnswered = now
                lastRateDay = rates["USD"]?.last?.day ?? lastRateDay
                for code in rates.keys { ratesFetched[code] = now }
                output.yield(.dailyRates(rates))
            }
        }

        // The central bank covers about thirty currencies. Yahoo has the rest, and all of them when the bank is out of reach.
        for code in demand.currencies.sorted() where !isRecent(ratesFetched[code], 6) && !isRecent(lastAsked["rate:" + code], 1) {
            guard !Task.isCancelled, !isPaused else { return }
            lastAsked["rate:" + code] = now
            guard let listing = await attempt({ try await self.client.listing("EUR\(code)=X", since: Day(year: 2015, month: 1, day: 1)) }) else {
                if lastFailed || isPaused || Task.isCancelled {
                    lastAsked["rate:" + code] = nil
                    return
                }
                continue
            }
            ratesFetched[code] = now
            output.yield(.dailyRates([code: listing.history.closes]))
        }
    }

    private func loadHistories() async {
        let now = Date()
        for (symbol, start) in demand.history.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }) where !unknown.contains(symbol) {
            if let known = histories[symbol], known.from <= start.advanced(by: 7), Day(known.fetched) == Day(now) { continue }
            if let asked = lastAsked["history:" + symbol], now.timeIntervalSince(asked) < 3600 { continue }
            guard !Task.isCancelled, !isPaused else { return }
            lastAsked["history:" + symbol] = now
            guard let listing = await attempt(symbol: symbol, { try await self.client.listing(symbol, since: start) }) else {
                // Without a connection the rest would fail too. The next round tries again.
                if lastFailed || isPaused || Task.isCancelled {
                    lastAsked["history:" + symbol] = nil
                    return
                }
                continue
            }
            units[symbol] = listing.unit
            // Prices can start later than the first purchase, for example after a listing moved.
            histories[symbol] = (min(start, listing.history.closes.first?.day ?? start), now)
            output.yield(.listing(symbol, listing))
            offer(listing.quote, for: symbol)
            lastAsked[symbol] = now
        }
    }

    private func pollQuotes() async {
        let interval = connected.contains(.yahoo) ? timing.pollWithStream : timing.pollWithoutStream
        for symbol in demand.live.sorted() where !unknown.contains(symbol) {
            let now = Date()
            if let tick = lastTick[symbol], now.timeIntervalSince(tick) < interval { continue }
            if let asked = lastAsked[symbol], now.timeIntervalSince(asked) < interval { continue }
            guard !Task.isCancelled, !isPaused else { return }
            lastAsked[symbol] = now
            guard let listing = await attempt(symbol: symbol, { try await self.client.listing(symbol) }) else {
                if lastFailed || isPaused || Task.isCancelled {
                    lastAsked[symbol] = nil
                    return
                }
                continue
            }
            units[symbol] = listing.unit
            offer(listing.quote, for: symbol)
        }
    }

    /// Takes a requested price unless the stream has a newer one.
    private func offer(_ quote: Quote, for symbol: String) {
        guard demand.live.contains(symbol) || demand.history[symbol] != nil else { return }
        if let tick = lastTick[symbol], Date().timeIntervalSince(tick) < 60 { return }
        if let known = latest[symbol], known.time > quote.time, known.previousClose != nil { return }
        accept(quote, for: symbol)
    }

    private var isPaused: Bool { busyUntil.map { $0 > Date() } ?? false }

    /// Makes one request and remembers how it went.
    private func attempt<T: Sendable>(symbol: String? = nil, _ request: @Sendable () async throws -> T) async -> T? {
        guard !isPaused else { return nil }
        defer { report() }
        do {
            let result = try await request()
            lastFailed = false
            busyUntil = nil
            return result
        } catch MarketError.busy {
            busyUntil = Date().addingTimeInterval(timing.pauseWhenBusy)
        } catch MarketError.unknownSymbol {
            lastFailed = false
            if let symbol {
                unknown.insert(symbol)
                output.yield(.unknown(symbol))
            }
        } catch MarketError.offline {
            lastFailed = true
        } catch {}
        return nil
    }

    private func report() {
        let new: Status =
            if demand.live.isEmpty && demand.currencies.isEmpty { .idle }
            else if !connected.isEmpty { .live }
            else if let busyUntil, busyUntil > Date() { .busy(until: busyUntil) }
            else if lastFailed { .offline }
            else if lastAsked.isEmpty { .connecting }
            else { .polling }
        guard new != status else { return }
        status = new
        output.yield(.status(new))
    }
}
