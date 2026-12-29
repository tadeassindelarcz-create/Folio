import Foundation

/// Where prices come from: the real services, or the simulation behind the sample portfolio.
public protocol MarketFeed: Sendable {
    var events: AsyncStream<MarketEngine.Event> { get }
    func update(_ demand: MarketDemand) async
    func refresh() async
    func stop() async
}

extension MarketEngine: MarketFeed {}
