import Foundation
import Testing

@testable import FolioCore

@Suite struct TypedNumberTests {
    @Test(arguments: [
        ("1.5", "en_US", "1.5"), ("1,5", "en_US", "1.5"), ("1,234", "en_US", "1234"), ("1,234.5", "en_US", "1234.5"), (".5", "en_US", "0.5"),
        ("1.5", "de_DE", "1.5"), ("1.234", "de_DE", "1234"), ("1,234", "de_DE", "1.234"), ("1.234.567,8", "de_DE", "1234567.8"),
        ("1.234", "cs_CZ", "1.234"), ("1 234,50", "cs_CZ", "1234.5"), ("12\u{A0}000", "cs_CZ", "12000"), ("0.123", "de_DE", "0.123"),
        ("1'000.25", "de_CH", "1000.25"), ("-3,5", "cs_CZ", "-3.5"), ("−3.5", "en_US", "-3.5"), ("0.00012345", "en_US", "0.00012345"),
    ])
    func reads(text: String, locale: String, expected: String) {
        #expect(TypedNumber.parse(text, locale: Locale(identifier: locale)) == d(expected))
    }

    @Test(arguments: ["", "-", "abc", "1.2.3", "12,34,5", "1,2,3.4.5", "5 kg", "1.5e3"])
    func refuses(text: String) {
        #expect(TypedNumber.parse(text, locale: Locale(identifier: "en_US")) == nil)
    }

    @Test func whatIsShownCanBeReadBack() {
        for id in ["en_US", "de_DE", "cs_CZ", "fr_FR"] {
            let locale = Locale(identifier: id)
            for number in ["0.1", "1234.567", "1000000", "0.00000001"] {
                #expect(TypedNumber.parse(TypedNumber.text(d(number), locale: locale), locale: locale) == d(number), "\(id) \(number)")
            }
        }
    }
}

@Suite struct TransactionDraftTests {
    private let account = UUID()
    private let share = Instrument(assetClass: .stock, symbol: "AAPL", name: "Apple", currency: "USD", quoteSymbol: "AAPL")

    @Test func saysWhatIsMissing() {
        var draft = TransactionDraft(currency: "EUR", date: at(2025, 1, 2))
        #expect(draft.problem == "Choose an investment.")
        draft.instrument = share
        #expect(draft.problem == "Choose an account.")
        draft.accountID = account
        #expect(draft.problem == "Enter how many you bought.")
        draft.quantity = 2
        #expect(draft.problem == "Enter the price per unit.")
        draft.price = 100
        #expect(draft.problem == nil)
        #expect(draft.transaction()?.cashEffect == -200)
    }

    @Test func aTradeInTheSharesCurrency() throws {
        var draft = TransactionDraft(instrument: share, accountID: account, currency: "EUR", date: at(2025, 1, 2))
        (draft.quantity, draft.price, draft.fee) = (d("1.5"), 200, 1)
        #expect(draft.currency == "USD")
        #expect(draft.total == 301)
        draft.kind = .sell
        #expect(draft.total == 299)
    }

    @Test func aTradePaidInAnotherCurrency() throws {
        var draft = TransactionDraft(instrument: share, accountID: account, currency: "EUR", date: at(2025, 1, 2))
        (draft.quantity, draft.price, draft.currency) = (1, 200, "EUR")
        #expect(draft.problem == "Enter the total in EUR.")
        draft.amount = 185
        let saved = try #require(draft.transaction())
        #expect(saved.amount == 185)
        #expect(saved.priceCurrency == "USD")
        #expect(TransactionDraft(saved, instrument: share).transaction() == saved)
    }

    @Test func savingWithoutAChangeKeepsTheExactTotal() throws {
        let imported = Transaction(
            accountID: account, instrumentID: share.id, kind: .buy, date: at(2025, 1, 2), quantity: d("0.3333"), price: d("150.02"),
            priceCurrency: "USD", amount: d("50.01"), fee: 1, currency: "USD", externalID: "X1", importID: UUID())
        var draft = TransactionDraft(imported, instrument: share)
        #expect(draft.transaction() == imported)
        draft.quantity = 1
        #expect(draft.transaction()?.grossAmount == d("150.02"))
        #expect(draft.transaction()?.externalID == "X1")
    }

    @Test func coinsArePaidInTheUsersCurrency() {
        let coin = Instrument(assetClass: .crypto, symbol: "BTC", name: "Bitcoin", currency: "USD", quoteSymbol: "BTC-USD")
        var draft = TransactionDraft(instrument: coin, accountID: account, currency: "CZK", date: at(2025, 1, 2))
        #expect([draft.priceCurrency, draft.currency] == ["CZK", "CZK"])
        draft.choose(share, own: "CZK")
        #expect([draft.priceCurrency, draft.currency] == ["USD", "USD"])
    }

    @Test func aDetourOverADepositKeepsTheTradesCurrency() {
        var draft = TransactionDraft(instrument: share, accountID: account, currency: "EUR", date: at(2025, 1, 2))
        draft.kind = .deposit
        draft.currency = "EUR"
        draft.kind = .sell
        #expect(draft.currency == "USD")
        #expect(!draft.isPaidInAnotherCurrency)
    }

    @Test func otherKindsKeepOnlyTheirFields() throws {
        var draft = TransactionDraft(kind: .dividend, instrument: share, accountID: account, currency: "EUR", date: at(2025, 1, 2))
        (draft.amount, draft.tax, draft.quantity) = (10, d("1.5"), 7)
        let dividend = try #require(draft.transaction())
        #expect(dividend.quantity == 0)
        #expect(dividend.cashEffect == d("8.5"))

        draft = TransactionDraft(kind: .split, instrument: share, accountID: account, currency: "USD", date: at(2025, 1, 2))
        #expect(draft.problem != nil)
        draft.splitRatio = 4
        #expect(draft.transaction()?.splitRatio == 4)

        draft = TransactionDraft(kind: .deposit, accountID: account, currency: "EUR", date: at(2025, 1, 2))
        draft.amount = 100
        #expect(draft.transaction()?.instrumentID == nil)
    }
}

@Suite struct ChartRangeTests {
    @Test func startsOnTheSameDate() {
        let day = Day(year: 2025, month: 3, day: 31)
        #expect(ChartRange.month.start(before: day) == Day(year: 2025, month: 2, day: 28))
        #expect(ChartRange.quarter.start(before: day) == Day(year: 2024, month: 12, day: 31))
        #expect(ChartRange.year.start(before: Day(year: 2024, month: 2, day: 29)) == Day(year: 2023, month: 2, day: 28))
        #expect(ChartRange.yearToDate.start(before: day) == Day(year: 2024, month: 12, day: 31))
        #expect(ChartRange.all.start(before: day) == nil)
    }

    @Test func thinningKeepsBothEnds() {
        let numbers = Array(0..<1000)
        let thin = numbers.thinned(to: 100)
        #expect(thin.count == 100)
        #expect(thin.first == 0 && thin.last == 999)
        #expect([1, 2].thinned(to: 100) == [1, 2])
    }
}

@MainActor @Suite struct ImportSessionTests {
    private let trades = """
        Date,Ticker,Type,Quantity,Price per share,Total Amount,Currency,FX Rate
        2025-01-03T14:30:00Z,AAPL,BUY - MARKET,1,$240,$240,USD,1.03
        """
    private let unknown = "Tag;Papier;Menge;Kurs;Bemerkung\n02.01.2025;ACME;3;10,50;x\n03.01.2025;ACME;-1;11;y"

    private func session(_ text: String, _ library: Library = Library()) async -> ImportSession {
        let session = ImportSession(fileName: "file.csv", library: library, currency: "EUR")
        await session.read { Data(text.utf8) }
        return session
    }

    @Test func aKnownFileGoesStraightToTheReview() async throws {
        var library = Library()
        let first = await session(trades)
        #expect(first.step == .review)
        #expect(first.newAccountName == "Revolut Stocks")
        first.newAccountName = "My shares"
        first.apply(to: &library)
        #expect(library.accounts.map(\.name) == ["My shares"])

        let second = await session(trades, library)
        #expect(second.accountID == library.accounts[0].id)
        #expect(second.plan?.hasChanges == false)
        second.accountID = nil
        #expect(second.plan?.newTransactionCount == 1)
    }

    @Test func anUnknownFileIsMatchedOnceAndRemembered() async throws {
        var library = Library()
        let first = await session(unknown)
        #expect(first.step == .columns)
        #expect(first.mapping.problem != nil)
        first.mapping.columns = [.date: 0, .symbol: 1, .quantity: 2, .price: 3]
        #expect(first.mapping.problem == nil)
        first.confirmColumns()
        #expect(first.step == .review)
        #expect(first.canGoBack)
        first.currency = "CZK"
        #expect(first.plan?.rows.map(\.transaction.kind) == [.buy, .sell])
        #expect(first.plan?.rows.map(\.transaction.currency) == ["CZK", "CZK"])
        first.apply(to: &library)
        #expect(library.savedMappings.count == 1)

        let second = await session(unknown + "\n04.01.2025;ACME;2;12;z", library)
        #expect(second.step == .review)
        #expect(second.plan?.rows.count == 3)
    }

    @Test func aRowCanBeLeftOut() async throws {
        var library = Library()
        let session = await session(trades + "\n2025-01-04T14:30:00Z,MSFT,BUY - MARKET,1,$400,$400,USD,1.03")
        session.plan?.rows[0].isIncluded = false
        session.apply(to: &library)
        #expect(library.transactions.count == 1)
        #expect(library.instruments.map(\.symbol) == ["MSFT"])
    }

    @Test func failuresAreExplained() async {
        #expect(await session("").step == .failed("The file is empty."))
        let unreadable = ImportSession(fileName: "a.csv", library: Library(), currency: "EUR")
        await unreadable.read { throw MarketError.offline }
        #expect(unreadable.step == .failed(MarketError.offline.localizedDescription))
    }
}

@MainActor @Suite struct WorkspaceTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Folio-\(UUID())")
    private let network = FakeNetwork()
    private let defaults = UserDefaults(suiteName: "folio-\(UUID())")!

    private func workspace() -> Workspace {
        defaults.set("EUR", forKey: "baseCurrency")
        network.answer("eurofxref-hist", .failure(.badResponse))
        let workspace = Workspace(
            store: LibraryStore(folder: folder), cache: MarketCache(file: folder.appending(path: "Market.json")),
            client: MarketClient(transport: network, spacing: .zero), defaults: defaults, timing: .quick)
        workspace.open()
        return workspace
    }

    private func buy(_ symbol: String?, _ ticker: String = "ACME", price: Decimal = 100) -> ((inout Library) -> Void) {
        { (library: inout Library) in
            let account = library.accounts.first ?? Account(name: "Broker", kind: .brokerage, currency: "EUR")
            library.upsert(account)
            let instrument = Instrument(assetClass: .stock, symbol: ticker, name: ticker, currency: "EUR", quoteSymbol: symbol)
            library.upsert(instrument)
            library.upsert(
                Transaction(
                    accountID: account.id, instrumentID: instrument.id, kind: .buy, date: Date(timeIntervalSince1970: 1_759_900_000), quantity: 2,
                    price: price, currency: "EUR"))
        }
    }

    @Test func editsAreSavedAndCanBeTakenBack() async throws {
        network.quote("ACME.DE", 110, currency: "EUR")
        let workspace = workspace()
        let before = try #require(workspace.edit(buy("ACME.DE")))
        #expect(workspace.portfolio.netWorth == 200)
        #expect(workspace.edit { _ in } == nil)

        try await eventually("the price arrives") { workspace.portfolio.netWorth == 220 }
        #expect(workspace.portfolio.unrealizedGain == 20)
        try await eventually("the history follows") { workspace.points(.all).last?.investments == 220 }
        try await eventually("the file is written") { try LibraryStore(folder: folder).load().transactions.count == 1 }

        workspace.replace(with: before)
        #expect(workspace.portfolio.netWorth == 0)
        workspace.close()
        #expect(try LibraryStore(folder: folder).load().isEmpty)
    }

    @Test func streamedPricesChangeTheTotal() async throws {
        network.quote("ACME.DE", 110, currency: "EUR")
        let workspace = workspace()
        workspace.edit(buy("ACME.DE"))
        try await eventually("the first price arrives") { workspace.portfolio.netWorth == 220 }
        // The engine asks for the history first. A newer price then comes over the stream.
        try await eventually("the stream moves the total") {
            network.opened.last { $0.host.contains("yahoo") }?.push(yahooMessage("ACME.DE", 120, currency: "EUR"))
            return workspace.portfolio.netWorth == 240
        }
        #expect(workspace.status == .live)
        workspace.close()
    }

    @Test func anInvestmentWithoutASymbolIsMatched() async throws {
        network.answer("search?q=ACME", .success(#"{"quotes":[{"symbol":"ACME.DE","quoteType":"ETF"}]}"#))
        network.quote("ACME.DE", 101, currency: "EUR", type: "ETF")
        let workspace = workspace()
        let before = workspace.edit(buy(nil))
        try await eventually("a symbol is found") { workspace.library.instruments.first?.quoteSymbol == "ACME.DE" }
        #expect(workspace.library.instruments[0].assetClass == .etf)
        #expect(workspace.portfolio.netWorth == 202)

        // Undoing and redoing must not lose the match.
        let after = workspace.library
        workspace.replace(with: try #require(before))
        var unmatched = after
        unmatched.instruments[0].quoteSymbol = nil
        workspace.replace(with: unmatched)
        #expect(workspace.library.instruments[0].quoteSymbol == "ACME.DE")
        workspace.close()
    }

    /// XTB does not say what currency a price in London is in.
    @Test func aGuessedCurrencyIsCorrected() async throws {
        network.quote("CSPX.L", 600, type: "ETF")
        network.quote("EURUSD=X", 1.2, type: "CURRENCY")
        let workspace = workspace()
        let statement = try parse("""
            ID;Type;Time;Symbol;Comment;Amount
            1;Stocks/ETF purchase;08.10.2025 10:00:00;CSPX.UK;OPEN BUY 2 @ 595.10;-990
            """, name: "EUR_1_2025.csv")
        workspace.edit { library in
            ImportPlan(statement: statement, fileName: "a.csv", library: library, account: nil, currency: "EUR").apply(to: &library)
        }
        #expect(workspace.portfolio.investments == 990)
        try await eventually("the price arrives") { abs(workspace.portfolio.investments - 1000) < 0.01 }
        #expect(workspace.library.instruments.map(\.currency) == ["USD"])
        workspace.close()
    }

    @Test func anInvestmentNobodyKnowsIsReported() async throws {
        network.answer("search?q=", .success(#"{"quotes":[]}"#))
        let workspace = workspace()
        workspace.edit(buy(nil))
        let id = workspace.library.instruments[0].id
        try await eventually("it is reported") { workspace.unmatched == [id] }
        // The last price paid stands in until something better is known.
        #expect(workspace.portfolio.netWorth == 200)
        workspace.edit {
            $0.instruments[0].isPricedByHand = true
            $0.instruments[0].manualPrices = [.init(date: Date(), price: 150)]
        }
        #expect(workspace.unmatched.isEmpty)
        #expect(workspace.portfolio.netWorth == 300)
        workspace.close()
    }

    @Test func aCorrectedTickerIsTriedAgain() async throws {
        network.answer("search?q=ACNE", .success(#"{"quotes":[]}"#))
        network.answer("search?q=ACME", .success(#"{"quotes":[{"symbol":"ACME.DE","quoteType":"ETF"}]}"#))
        network.quote("ACME.DE", 101, currency: "EUR", type: "ETF")
        let workspace = workspace()
        workspace.edit(buy(nil, "ACNE"))
        try await eventually("it is reported") { workspace.unmatched.count == 1 }
        #expect(workspace.pricePoints(workspace.library.instruments[0], .all).map(\.price) == [100])
        workspace.edit { $0.instruments[0].symbol = "ACME" }
        try await eventually("the right one is found") { workspace.library.instruments[0].quoteSymbol == "ACME.DE" }
        #expect(workspace.unmatched.isEmpty)
        workspace.close()
    }

    @Test func whatIsAddedDuringASearchIsFoundToo() async throws {
        for ticker in ["ONE", "TWO", "SIX"] {
            network.answer("search?q=\(ticker)", .success(#"{"quotes":[{"symbol":"\#(ticker).DE","quoteType":"ETF"}]}"#))
            network.quote("\(ticker).DE", 101, currency: "EUR", type: "ETF")
        }
        let workspace = workspace()
        for ticker in ["ONE", "TWO", "SIX"] {
            workspace.edit(buy(nil, ticker))
            await Task.yield()
        }
        try await eventually("all are found") { workspace.library.instruments.allSatisfy { $0.quoteSymbol != nil } }
        workspace.close()
    }

    @Test func anInvestmentPricedByHandIsLeftAlone() async throws {
        network.answer("search?q=", .success(#"{"quotes":[{"symbol":"ACME.DE","quoteType":"ETF"}]}"#))
        network.quote("ACME.DE", 101, currency: "EUR", type: "ETF")
        let workspace = workspace()
        workspace.edit {
            buy(nil)(&$0)
            $0.instruments[0].isPricedByHand = true
        }
        try await Task.sleep(for: .milliseconds(80))
        #expect(!network.asked.contains { $0.contains("search") })
        #expect(workspace.unmatched.isEmpty)
        #expect(workspace.portfolio.netWorth == 200)
        #expect(workspace.pricePoints(workspace.library.instruments[0], .all).map(\.price) == [100])
        workspace.close()
    }

    @Test func offersThePriceOfADay() async throws {
        network.quote("BTC-USD", 60_000, type: "CRYPTOCURRENCY")
        network.quote("EURUSD=X", 1.2, type: "CURRENCY")
        network.quote("EURCZK=X", 24, type: "CURRENCY")
        network.quote("SHRE", 200)
        let workspace = workspace()
        let coin = Instrument(assetClass: .crypto, symbol: "BTC", name: "Bitcoin", currency: "USD", quoteSymbol: "BTC-USD")
        let share = Instrument(assetClass: .stock, symbol: "SHRE", name: "Share", currency: "USD", quoteSymbol: "SHRE")
        let today = Day(Date())
        #expect(try await workspace.price(of: coin, on: today, in: "EUR") == .init(amount: 50_000, currency: "EUR", isNow: true))
        #expect(try await workspace.price(of: coin, on: today, in: "CZK") == .init(amount: 1_200_000, currency: "CZK", isNow: true))
        #expect(try await workspace.price(of: share, on: today, in: "EUR") == .init(amount: 200, currency: "USD", isNow: true))
        // The fake history starts on 8 October 2025.
        let first = Day(year: 2025, month: 10, day: 8)
        #expect(try await workspace.price(of: share, on: first, in: "EUR") == .init(amount: 199, currency: "USD", isNow: false))
        #expect(try await workspace.price(of: share, on: first.advanced(by: -9), in: "EUR") == .init(amount: nil, currency: "USD", isNow: false))
        network.answer("/chart/SHRE", .failure(.offline))
        await #expect(throws: MarketError.offline) { try await workspace.price(of: share, on: today, in: "EUR") }

        workspace.showSample()
        #expect(try await workspace.price(of: coin, on: today, in: "EUR")?.currency == "EUR")
        #expect(try await workspace.price(of: share, on: today, in: "EUR") == nil)
        workspace.close()
    }

    @Test func coinChartsAreInTheMainCurrency() async throws {
        network.quote("BTC-USD", 60_000, type: "CRYPTOCURRENCY")
        network.quote("EURUSD=X", 1.2, type: "CURRENCY")
        let workspace = workspace()
        let coin = Instrument(assetClass: .crypto, symbol: "BTC", name: "Bitcoin", currency: "USD", quoteSymbol: "BTC-USD")
        workspace.edit { library in
            let account = Account(name: "Wallet", kind: .crypto, currency: "EUR")
            library.upsert(account)
            library.upsert(coin)
            library.upsert(
                Transaction(
                    accountID: account.id, instrumentID: coin.id, kind: .buy, date: Date(timeIntervalSince1970: 1_759_900_000), quantity: 1,
                    price: 45_000, currency: "EUR"))
        }
        try await eventually("prices and rates arrive") {
            workspace.portfolio.holdings.first?.priceCurrency == "EUR" && workspace.portfolio.holdings[0].priceSource == .live
                && workspace.pricePoints(coin, .all).count > 1
        }
        #expect(close(workspace.pricePoints(coin, .all).last?.price, workspace.portfolio.holdings[0].price ?? 0))
        #expect(close(workspace.portfolio.holdings[0].price, 50_000))
        workspace.close()
    }

    @Test func theSampleNeverTouchesTheOwnData() async throws {
        let workspace = workspace()
        workspace.edit(buy("ACME.DE"))
        let own = workspace.library
        workspace.showSample()
        #expect(workspace.isSample)
        #expect(workspace.portfolio.holdings.count == 10)
        workspace.edit { $0.accounts = []; $0.transactions = [] }
        workspace.close()
        #expect(try LibraryStore(folder: folder).load() == own)
        workspace.leaveSample()
        #expect(workspace.library == own)
        #expect(!workspace.isSample)
        workspace.close()
    }

    @Test func aDamagedFileIsNeverOverwritten() throws {
        let store = LibraryStore(folder: folder)
        var library = Library()
        buy("ACME.DE")(&library)
        try store.save(library, now: at(2025, 1, 1))
        try store.save(library, now: at(2025, 1, 2))
        try Data("broken".utf8).write(to: store.file)

        let workspace = workspace()
        #expect(workspace.openProblem == .damaged)
        workspace.edit(buy("ACME.DE"))
        workspace.saveNow()
        #expect(try String(contentsOf: store.file, encoding: .utf8) == "broken")

        try workspace.recover(from: store.backups.first)
        #expect(workspace.openProblem == nil)
        #expect(workspace.library.transactions.count == 1)
        #expect(try store.load() == workspace.library)
        workspace.close()
    }

    @Test func theMainCurrencyIsRemembered() throws {
        let workspace = workspace()
        workspace.baseCurrency = "CZK"
        workspace.costMethod = .firstIn
        workspace.close()
        #expect(defaults.string(forKey: "baseCurrency") == "CZK")
        #expect(defaults.string(forKey: "costMethod") == "firstIn")
    }

    @Test func gainOverAPeriodIsNotDisturbedBySales() async throws {
        var world = World()
        world.add(.buy, world.fund, day: 0, "10", amount: "1000")
        world.add(.sell, world.fund, day: 10, "10", amount: "1500")
        let history = PortfolioHistory.build(
            library: world.library, positions: world.ledger, cash: CashLedger(library: world.library), converter: world.converter,
            baseCurrency: "EUR", today: World.start.advanced(by: 12))
        #expect(history.last?.gain == 500)
        #expect(history.last?.investments == 0)
    }
}
