import Foundation
import Testing

@testable import FolioCore

/// A small world to calculate in: a broker, a crypto account, and rates of 1.25 dollars and 25 koruna per euro.
struct World {
    var library = Library()
    var prices = PriceBook()
    var rates = RateTable()
    var base = "EUR"
    var method = CostMethod.average
    let broker = Account(name: "Broker", kind: .brokerage, currency: "EUR", cashPolicy: .followsTransactions)
    let wallet = Account(name: "Wallet", kind: .crypto, currency: "EUR")
    let fund = Instrument(assetClass: .etf, symbol: "FUND", name: "Fund", currency: "EUR", quoteSymbol: "FUND.DE")
    let share = Instrument(assetClass: .stock, symbol: "SHRE", name: "Share", currency: "USD", quoteSymbol: "SHRE")
    let coin = Instrument(assetClass: .crypto, symbol: "BTC", name: "Bitcoin", currency: "USD", quoteSymbol: "BTC-USD")

    static let start = Day(year: 2025, month: 1, day: 1)

    init() {
        library.accounts = [broker, wallet]
        library.instruments = [fund, share, coin]
        rates.merge(daily: [
            "USD": DaySeries([(Self.start, 1.25), (Self.start.advanced(by: 100), 1)]),
            "CZK": DaySeries([(Self.start, 25)]),
        ])
    }

    mutating func add(
        _ kind: Transaction.Kind, _ instrument: Instrument?, day: Int, _ quantity: String = "0", amount: String? = nil,
        fee: String = "0", tax: String = "0", currency: String = "EUR", price: String? = nil, ratio: String? = nil, in account: Account? = nil
    ) {
        library.transactions.append(
            Transaction(
                accountID: (account ?? broker).id, instrumentID: instrument?.id, kind: kind, date: Self.start.advanced(by: day).noon,
                quantity: d(quantity), price: price.map(d), amount: amount.map(d), fee: d(fee), tax: d(tax), currency: currency,
                splitRatio: ratio.map(d)))
    }

    var converter: Converter { Converter(rates: rates, prices: prices) }
    var ledger: PositionLedger { PositionLedger(library: library, converter: converter, baseCurrency: base, method: method) }
    var cash: CashLedger { CashLedger(library: library) }
    func position(_ instrument: Instrument) throws -> Position { try #require(ledger.positions[instrument.id]) }
    var portfolio: Portfolio {
        Portfolio(library: library, positions: ledger, cash: cash, converter: converter, baseCurrency: base)
    }
    func history(days: Int) -> [HistoryPoint] {
        PortfolioHistory.build(
            library: library, positions: ledger, cash: cash, converter: converter, baseCurrency: base, today: Self.start.advanced(by: days))
    }
}

func close(_ a: Double?, _ b: Double, within tolerance: Double = 0.000_001) -> Bool { a.map { abs($0 - b) <= tolerance } ?? false }

@Suite struct PositionTests {
    private func tradingWorld() -> World {
        var world = World()
        world.add(.buy, world.fund, day: 1, "10", amount: "1000", fee: "1")
        world.add(.buy, world.fund, day: 2, "10", amount: "1200", fee: "1")
        world.add(.sell, world.fund, day: 3, "5", amount: "650", fee: "1")
        return world
    }

    @Test func averageCost() throws {
        let world = tradingWorld()
        let position = try world.position(world.fund)
        #expect(position.quantity == 15)
        #expect(close(position.cost, 1651.5))  // 2202 × 15/20
        #expect(close(position.realizedGain, 98.5))  // 649 − 2202 × 5/20
        #expect(close(position.averagePrice, 110))
    }

    @Test func firstInFirstOut() throws {
        var world = tradingWorld()
        world.method = .firstIn
        let position = try world.position(world.fund)
        #expect(close(position.cost, 1701.5))  // half of 1001, plus 1201
        #expect(close(position.realizedGain, 148.5))  // 649 − 500.5
    }

    @Test func sellingEverythingLeavesNothing() throws {
        var world = tradingWorld()
        world.add(.sell, world.fund, day: 4, "15", amount: "1700")
        let position = try world.position(world.fund)
        #expect(position.quantity == 0)
        #expect(position.cost == 0)
        #expect(position.accounts.isEmpty)
        #expect(close(position.realizedGain, 650 - 1 + 1700 - 2202))
    }

    @Test func foreignPurchasesUseTheRateOfTheirDay() throws {
        var world = World()
        world.add(.buy, world.share, day: 0, "4", amount: "500", currency: "USD")  // 1.25 per euro
        world.add(.buy, world.share, day: 100, "4", amount: "500", currency: "USD")  // 1.00 per euro
        let position = try world.position(world.share)
        #expect(close(position.cost, 400 + 500))
        #expect(close(position.averagePrice, 125))
        #expect(position.isCostKnown)
    }

    @Test func paidInAnotherCurrencyThanThePrice() throws {
        var world = World()
        world.add(.buy, world.share, day: 0, "4", amount: "400", fee: "1", currency: "EUR", price: "124")
        world.library.transactions[0].priceCurrency = "USD"
        let position = try world.position(world.share)
        #expect(close(position.cost, 401))
        #expect(close(position.averagePrice, 124))
    }

    @Test func aMissingRateIsReported() throws {
        var world = World()
        world.add(.buy, world.fund, day: 0, "1", amount: "10", currency: "GEL")
        #expect(try !world.position(world.fund).isCostKnown)
    }

    @Test func splitsKeepTheCost() throws {
        for (quantity, ratio) in [("27", nil), ("0", "10")] as [(String, String?)] {
            var world = World()
            world.add(.buy, world.fund, day: 1, "1", amount: "300")
            world.add(.buy, world.fund, day: 2, "2", amount: "600")
            world.add(.split, world.fund, day: 3, quantity, ratio: ratio)
            world.add(.sell, world.fund, day: 4, "10", amount: "400")
            let position = try world.position(world.fund)
            #expect(position.quantity == 20)
            #expect(close(position.cost, 600))
            #expect(close(position.realizedGain, 100))
        }
    }

    @Test func aReverseSplitTakesUnitsAway() throws {
        var world = World()
        world.add(.buy, world.fund, day: 1, "30", amount: "300")
        world.add(.split, world.fund, day: 3, "-27")
        let position = try world.position(world.fund)
        #expect(position.quantity == 3)
        #expect(close(position.cost, 300))
    }

    @Test func splitsBookedLateCountFromTheRealDay() throws {
        var world = World()
        world.prices.histories["FUND.DE"] = PriceHistory(
            currency: "EUR", closes: DaySeries([(World.start, 10)]), splits: [.init(day: World.start.advanced(by: 3), ratio: 10)], fetched: Date())
        world.add(.buy, world.fund, day: 1, "1", amount: "100")
        world.add(.buy, world.fund, day: 4, "5", amount: "50")
        world.add(.split, world.fund, day: 6, "9")
        let position = try world.position(world.fund)
        #expect(position.quantity == 15)
        #expect(world.ledger.steps[world.fund.id]?.map(\.quantity) == [1, 10, 15])
    }

    @Test func movingCoinsKeepsWhatWasPaid() throws {
        var world = World()
        world.add(.buy, world.coin, day: 1, "0.5", amount: "20000", in: world.broker)
        world.add(.transferOut, world.coin, day: 5, "0.5", in: world.broker)
        world.add(.transferIn, world.coin, day: 5, "0.4995", amount: "30000", currency: "USD", in: world.wallet)
        let position = try world.position(world.coin)
        #expect(position.quantity == d("0.4995"))
        #expect(close(position.cost, 20000))
        #expect(position.accounts[world.broker.id] == nil)
        #expect(position.accounts[world.wallet.id]?.quantity == d("0.4995"))
        #expect(!position.isCostEstimated)
    }

    @Test func coinsFromElsewhereCostWhatTheyWereWorth() throws {
        var world = World()
        world.prices.histories["BTC-USD"] = PriceHistory(
            currency: "USD", closes: DaySeries([(World.start, 50000)]), fetched: Date())
        world.add(.transferIn, world.coin, day: 5, "0.1", in: world.wallet)
        let position = try world.position(world.coin)
        #expect(close(position.cost, 4000))  // 0.1 × 50,000 ÷ 1.25
        #expect(position.isCostEstimated)
    }

    @Test func rewardsAreAllGain() throws {
        var world = World()
        world.add(.reward, world.coin, day: 1, "0.001", amount: "50", in: world.wallet)
        world.prices.quotes["BTC-USD"] = Quote(price: 60000, currency: "USD", time: Date())
        let holding = try #require(world.portfolio.holdings.first)
        #expect(close(holding.unrealizedGain, 60))
    }

    @Test func sellingMoreThanWasBoughtIsFlagged() throws {
        var world = World()
        world.add(.buy, world.fund, day: 1, "6", amount: "600")
        world.add(.sell, world.fund, day: 2, "10", amount: "1100")
        let position = try world.position(world.fund)
        #expect(position.quantity == 0)
        #expect(position.missingUnits == 4)
        #expect(close(position.realizedGain, 60))  // only the six units with a known cost: 660 − 600
    }

    @Test func aRoundingDifferenceIsNotFlagged() throws {
        var world = World()
        world.add(.buy, world.fund, day: 1, "1.23456789", amount: "100")
        world.add(.sell, world.fund, day: 2, "1.2345679", amount: "110")
        let position = try world.position(world.fund)
        #expect(position.quantity == 0)
        #expect(position.missingUnits == 0)
    }

    @Test func dividendsAfterTax() throws {
        var world = World()
        world.add(.buy, world.share, day: 0, "4", amount: "500", currency: "USD")
        world.add(.dividend, world.share, day: 1, amount: "12.5", currency: "USD")
        world.add(.tax, world.share, day: 1, amount: "2.5", currency: "USD")
        #expect(close(try world.position(world.share).income, 8))
    }

    @Test func swappingCoinsUsesTheirPrices() throws {
        var world = World()
        let ether = Instrument(assetClass: .crypto, symbol: "ETH", name: "Ethereum", currency: "USD", quoteSymbol: "ETH-USD")
        world.library.instruments.append(ether)
        world.prices.histories["BTC-USD"] = PriceHistory(
            currency: "USD", closes: DaySeries([(World.start, 50000)]), fetched: Date())
        world.add(.buy, world.coin, day: 1, "0.1", amount: "3000", in: world.wallet)
        world.add(.sell, world.coin, day: 2, "0.05", amount: "0.05", currency: "BTC", in: world.wallet)
        world.add(.buy, ether, day: 2, "1", amount: "0.05", currency: "BTC", in: world.wallet)
        #expect(close(try world.position(ether).cost, 2000))  // 0.05 × 50,000 ÷ 1.25
        #expect(close(try world.position(world.coin).realizedGain, 500))
        #expect(world.cash.amounts.isEmpty)
    }
}

@Suite struct CashTests {
    private func amount(_ world: World, _ currency: String = "EUR") -> Decimal? {
        world.cash.amounts.first { $0.key.currency == currency }?.value
    }

    @Test func followsEveryTransaction() {
        var world = World()
        world.add(.deposit, nil, day: 0, amount: "2000")
        world.add(.buy, world.fund, day: 1, "10", amount: "1000", fee: "2")
        world.add(.dividend, world.fund, day: 2, amount: "10", tax: "1.5")
        world.add(.interest, nil, day: 2, amount: "0.5")
        world.add(.sell, world.fund, day: 3, "1", amount: "110", fee: "1")
        world.add(.withdrawal, nil, day: 4, amount: "500")
        #expect(amount(world) == 616)
        #expect(world.cash.incomplete.isEmpty)
    }

    @Test func aKnownBalanceCorrectsTheSum() {
        var world = World()
        world.add(.buy, world.fund, day: 5, "1", amount: "100")
        world.library.balances = [
            BalanceEntry(accountID: world.broker.id, date: World.start.advanced(by: 10).noon, amount: 250, currency: "EUR")
        ]
        world.add(.buy, world.fund, day: 20, "1", amount: "50")
        #expect(amount(world) == 200)
        // The balance is known on day 10, so before the purchase on day 5 it was 350, and 250 after.
        #expect(world.cash.steps.values.first?.map(\.amount) == [250, 250, 200])
    }

    @Test func missingDepositsDoNotGiveNegativeCash() {
        var world = World()
        world.add(.buy, world.fund, day: 5, "1", amount: "100")
        #expect(amount(world) == 0)
        #expect(world.cash.incomplete == [world.broker.id])
    }

    @Test func enteredBalancesAddUpOverPockets() {
        var world = World()
        let bank = Account(name: "Bank", kind: .bank, currency: "EUR")
        world.library.accounts.append(bank)
        for (day, amount, currency, pocket) in [
            (0, "100", "EUR", "Current"), (5, "80", "EUR", "Current"), (3, "30", "EUR", "Savings"), (1, "2500", "CZK", "Current"),
        ] {
            world.library.balances.append(
                BalanceEntry(
                    accountID: bank.id, date: World.start.advanced(by: day).noon, amount: d(amount), currency: currency, pocket: pocket))
        }
        let summary = world.portfolio.accounts.first { $0.id == bank.id }
        #expect(close(summary?.cash, 80 + 30 + 100))
        #expect(close(world.portfolio.netWorth, 210))
    }
}

@Suite struct PortfolioTests {
    private func world() -> World {
        var world = World()
        world.add(.deposit, nil, day: 0, amount: "2000")
        world.add(.buy, world.fund, day: 1, "10", amount: "1000")
        world.add(.buy, world.share, day: 1, "2", amount: "400", currency: "EUR")
        world.prices.quotes["FUND.DE"] = Quote(price: 110, currency: "EUR", previousClose: 100, time: Date())
        world.prices.quotes["SHRE"] = Quote(price: 300, currency: "USD", previousClose: 320, time: Date())
        return world
    }

    @Test func totals() throws {
        let portfolio = world().portfolio
        // The newest dollar rate is 1.00, so the shares are worth 600.
        #expect(close(portfolio.investments, 1100 + 600))
        #expect(close(portfolio.cash, 600))
        #expect(close(portfolio.netWorth, 2300))
        #expect(close(portfolio.unrealizedGain, 300))
        #expect(close(portfolio.unrealizedRatio, 300.0 / 1400))
        #expect(close(portfolio.dayChange, 100 - 40))
        #expect(portfolio.holdings.map(\.instrument.symbol) == ["FUND", "SHRE"])
        #expect(portfolio.unpriced.isEmpty)
    }

    @Test func anotherMainCurrency() {
        var world = world()
        world.base = "CZK"
        #expect(close(world.portfolio.netWorth, 2300 * 25))
    }

    @Test func aLiveRateWinsOverTheDailyOne() {
        var world = world()
        world.rates.setLive("USD", perEuro: 2)
        #expect(close(world.portfolio.investments, 1100 + 300))
    }

    @Test func withoutAFeedOtherPricesAreUsed() throws {
        var world = World()
        let pension = Instrument(
            assetClass: .fund, symbol: "", name: "Pension fund", currency: "EUR", isPricedByHand: true,
            manualPrices: [.init(date: World.start.noon, price: 2), .init(date: World.start.advanced(by: 9).noon, price: 3)])
        world.library.instruments.append(pension)
        world.add(.buy, pension, day: 1, "100", amount: "200")
        world.add(.buy, world.fund, day: 1, "10", amount: "1000")
        let holdings = world.portfolio.holdings
        #expect(holdings.map { $0.value ?? 0 } == [1000, 300])
        #expect(holdings.map(\.priceSource) == [.lastTrade, .manual])

        // A purchase after the last price by hand knows better.
        world.add(.buy, pension, day: 20, "100", amount: "400", price: "4")
        #expect(world.portfolio.holdings.first { $0.id == pension.id }?.value == 800)
        let values = world.history(days: 21).map { $0.investments - 1000 }
        #expect(values == Array(repeating: 200, count: 8) + Array(repeating: 300, count: 11) + [800, 800])
    }

    @Test func coinsArePricedInTheMainCurrency() throws {
        var world = World()
        world.add(.buy, world.coin, day: 1, "0.5", amount: "20000", price: "40000", in: world.wallet)
        world.prices.quotes["BTC-USD"] = Quote(price: 60000, currency: "USD", previousClose: 50000, time: Date())
        world.rates.setLive("USD", perEuro: 1.2)
        let holding = try #require(world.portfolio.holdings.first)
        #expect(close(holding.price, 50000))
        #expect(holding.priceCurrency == "EUR")
        #expect(close(holding.position.averagePrice, 40000))
        #expect(holding.position.priceCurrency == "EUR")
        #expect(close(holding.value, 25000))
        #expect(close(holding.dayChangeRatio, 0.2))
        world.base = "CZK"
        #expect(close(try world.position(world.coin).averagePrice, 1_000_000))
    }

    @Test func soldHoldingsMoveToTheClosedList() throws {
        var world = world()
        world.add(.sell, world.fund, day: 9, "10", amount: "1200")
        let portfolio = world.portfolio
        #expect(portfolio.holdings.map(\.instrument.symbol) == ["SHRE"])
        #expect(portfolio.closed.map(\.instrument.symbol) == ["FUND"])
        #expect(close(portfolio.realizedGain, 200))
    }

    @Test func valuesWithoutARateAreListed() {
        var world = world()
        world.prices.quotes["FUND.DE"]?.currency = "GEL"
        #expect(world.portfolio.unpriced == ["FUND"])
    }

    /// Right after an import nothing has a price. That must not look like an empty account.
    @Test func anUnknownTotalIsNotZero() {
        var world = World()
        world.add(.buy, world.fund, day: 0, "1", amount: "10", currency: "GEL")
        let unknown = world.portfolio
        #expect(unknown.isUnknown)
        #expect(unknown.accounts.contains { $0.isPartial && $0.knownTotal == nil })

        let known = self.world().portfolio
        #expect(!known.isUnknown)
        #expect(known.accounts.allSatisfy { !$0.isPartial && $0.knownTotal == $0.total })
    }

    @Test func holdingsAreSharedOutOverAccounts() {
        var world = world()
        world.add(.buy, world.fund, day: 2, "30", amount: "3000", in: world.wallet)
        let accounts = world.portfolio.accounts
        #expect(close(accounts[0].investments, 1100 + 600))
        #expect(close(accounts[1].investments, 3300))
    }
}

@Suite struct HistoryTests {
    @Test func valuesEveryDay() throws {
        var world = World()
        world.add(.deposit, nil, day: 0, amount: "500")
        world.add(.buy, world.fund, day: 2, "2", amount: "200")
        world.add(.sell, world.fund, day: 4, "1", amount: "130")
        world.prices.histories["FUND.DE"] = PriceHistory(
            currency: "EUR", closes: DaySeries((0..<6).map { (World.start.advanced(by: $0), 100 + Double($0) * 10) }), fetched: Date())
        let history = world.history(days: 6)
        #expect(history.map(\.cash) == [500, 500, 300, 300, 430, 430, 430])
        #expect(history.map(\.investments) == [0, 0, 240, 260, 140, 150, 150])
        #expect(history.map(\.invested) == [0, 0, 200, 200, 100, 100, 100])
    }

    @Test func splitAdjustedPricesAreTurnedBack() {
        var world = World()
        // The real price was 1000 before a ten-for-one split on day 3 and 100 after it.
        world.prices.histories["FUND.DE"] = PriceHistory(
            currency: "EUR", closes: DaySeries((0..<6).map { (World.start.advanced(by: $0), 100.0) }),
            splits: [.init(day: World.start.advanced(by: 3), ratio: 10)], fetched: Date())
        world.add(.buy, world.fund, day: 1, "2", amount: "2000", in: world.wallet)
        #expect(MissingSplit.find(in: world.library, prices: world.prices).map(\.ratio) == [10])

        world.library.transactions += MissingSplit.find(in: world.library, prices: world.prices)[0].transactions(currency: "EUR")
        #expect(MissingSplit.find(in: world.library, prices: world.prices).isEmpty)
        #expect(world.history(days: 5).map(\.investments) == [2000, 2000, 2000, 2000, 2000])
    }

    @Test func splitsThatTheStatementAlreadyCountsAreNotOffered() {
        func missing(_ change: (inout World) -> Void) -> Int {
            var world = World()
            world.prices.histories["FUND.DE"] = PriceHistory(
                currency: "EUR", closes: DaySeries((0..<9).map { (World.start.advanced(by: $0), 100.0) }),
                splits: [.init(day: World.start.advanced(by: 5), ratio: 10)], fetched: Date())
            change(&world)
            return MissingSplit.find(in: world.library, prices: world.prices).count
        }
        func purchase(_ world: inout World, units: Decimal, price: Decimal) {
            world.add(.buy, world.fund, day: 1, "0", amount: "2000")
            world.library.transactions[0].quantity = units
            world.library.transactions[0].price = price
            world.library.transactions[0].priceCurrency = "EUR"
        }
        #expect(missing { purchase(&$0, units: 2, price: 1000) } == 1)
        // Some statements list old trades in today's units.
        #expect(missing { purchase(&$0, units: 20, price: 100) } == 0)
        // Others swap the old shares for new ones.
        #expect(missing {
            purchase(&$0, units: 2, price: 1000)
            $0.add(.sell, $0.fund, day: 5, "2", amount: "2000")
        } == 0)
    }

    @Test func splitsBeforeTheFirstPurchaseDoNotMatter() {
        var world = World()
        world.prices.histories["FUND.DE"] = PriceHistory(
            currency: "EUR", closes: DaySeries([(World.start, 1)]), splits: [.init(day: World.start, ratio: 4)], fetched: Date())
        world.add(.buy, world.fund, day: 1, "2", amount: "2000")
        #expect(MissingSplit.find(in: world.library, prices: world.prices).isEmpty)
    }

    @Test func tenYearsAreFast() {
        var world = World()
        for index in 0..<60 {
            let instrument = Instrument(assetClass: .stock, symbol: "S\(index)", name: "", currency: "USD", quoteSymbol: "S\(index)")
            world.library.instruments.append(instrument)
            world.prices.histories["S\(index)"] = PriceHistory(
                currency: "USD", closes: DaySeries((0..<3650).map { (World.start.advanced(by: $0), 100 + Double($0 % 50)) }), fetched: Date())
            for month in 0..<100 { world.add(.buy, instrument, day: month * 30, "1", amount: "100", currency: "USD") }
        }
        let clock = ContinuousClock()
        var count = 0
        let elapsed = clock.measure { count = world.history(days: 3650).count }
        #expect(count == 3651)
        #expect(elapsed < .seconds(5))
    }
}
