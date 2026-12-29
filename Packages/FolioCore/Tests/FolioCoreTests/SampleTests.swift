import Foundation
import Testing

@testable import FolioCore

@Suite struct SampleTests {
    private let today = Day(year: 2026, month: 3, day: 11)

    @Test func theSampleAddsUp() {
        let library = SampleData.library(today: today)
        let (prices, rates) = SampleData.market(today: today)
        let converter = Converter(rates: rates, prices: prices)
        let positions = PositionLedger(library: library, converter: converter, baseCurrency: "EUR", method: .average)
        let cash = CashLedger(library: library)
        let portfolio = Portfolio(library: library, positions: positions, cash: cash, converter: converter, baseCurrency: "EUR")
        #expect(portfolio.holdings.count == 10)
        #expect(portfolio.unpriced.isEmpty)
        #expect(cash.incomplete.isEmpty)
        #expect(portfolio.netWorth > 40_000 && portfolio.netWorth < 90_000, "\(portfolio.netWorth)")
        #expect(portfolio.unrealizedGain > 0)
        #expect(portfolio.realizedGain > 0)

        let history = PortfolioHistory.build(
            library: library, positions: positions, cash: cash, converter: converter, baseCurrency: "EUR", today: today)
        #expect(history.count > 1000)
        #expect(history.allSatisfy { $0.cash >= 0 && $0.investments >= 0 })
        #expect(abs((history.last?.investments ?? 0) - portfolio.investments) / portfolio.investments < 0.001)
        #expect(MissingSplit.find(in: library, prices: prices).isEmpty)
    }

    @Test func theSampleIsTheSameEveryTime() {
        #expect(SampleData.market(today: today).prices.histories == SampleData.market(today: today).prices.histories)
        #expect(SampleData.library(today: today).transactions.map(\.amount) == SampleData.library(today: today).transactions.map(\.amount))
    }

    @Test func samplePricesMove() async throws {
        let feed = SampleMarket(quotes: SampleData.market(today: today).prices.quotes, pace: .milliseconds(1))
        await feed.update(MarketDemand())
        var changes = 0
        for await event in feed.events {
            if case .quotes(let quotes) = event {
                changes += 1
                #expect(quotes["0P0000SAMPLE"] == nil)
            }
            if changes == 5 { break }
        }
        await feed.stop()
        #expect(changes == 5)
    }
}
