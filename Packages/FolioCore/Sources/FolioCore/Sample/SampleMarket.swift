import Foundation

/// Moves the sample prices a little every second or so.
public actor SampleMarket: MarketFeed {
    public nonisolated let events: AsyncStream<MarketEngine.Event>
    private let output: AsyncStream<MarketEngine.Event>.Continuation
    private var quotes: [String: Quote]
    private var random = SeededRandom(seed: 7)
    private var ticker: Task<Void, Never>?
    private let pace: Duration

    public init(quotes: [String: Quote], pace: Duration = .milliseconds(900)) {
        self.quotes = quotes
        self.pace = pace
        (events, output) = AsyncStream.makeStream(of: MarketEngine.Event.self)
    }

    public func update(_ demand: MarketDemand) {
        guard ticker == nil else { return }
        output.yield(.status(.live))
        ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: pace)
                guard !Task.isCancelled else { return }
                move()
            }
        }
    }

    public func refresh() {}

    public func stop() {
        ticker?.cancel()
        ticker = nil
    }

    private func move() {
        var changed: [String: Quote] = [:]
        // The bond fund is priced once a day, like real funds.
        for symbol in quotes.keys.sorted() where !symbol.hasPrefix("0P") && Double.random(in: 0..<1, using: &random) < 0.35 {
            guard var quote = quotes[symbol] else { continue }
            quote.price *= 1 + random.normal() * (symbol.hasSuffix("-USD") ? 0.0006 : 0.0002)
            quote.time = Date()
            quotes[symbol] = quote
            changed[symbol] = quote
        }
        if !changed.isEmpty { output.yield(.quotes(changed)) }
    }
}
