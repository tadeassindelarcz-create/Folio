import Foundation
import Observation

/// The open portfolio: what was entered, what it is worth right now and how it got there.
///
/// Screens read from it and change it only through `edit`, so that saving, prices and totals always follow.
@MainActor @Observable
public final class Workspace {
    // MARK: What the screens show

    public private(set) var library = Library()
    public private(set) var portfolio = Portfolio.empty
    public private(set) var history: [HistoryPoint] = []
    public private(set) var prices = PriceBook()
    public private(set) var status = MarketEngine.Status.idle
    /// When a price last arrived.
    public private(set) var lastUpdate: Date?
    /// Investments that no price service seems to know.
    public private(set) var unmatched: Set<UUID> = []
    public private(set) var missingSplits: [MissingSplit] = []
    public private(set) var isSample = false
    /// Set when the save file could not be opened. Nothing is saved until that is solved.
    public private(set) var openProblem: LibraryStore.Problem?
    public private(set) var saveProblem: String?

    // MARK: Settings

    public var baseCurrency: String {
        didSet {
            guard baseCurrency != oldValue else { return }
            defaults.set(baseCurrency, forKey: Key.baseCurrency)
            recalculate()
            updateDemand()
        }
    }

    public var costMethod: CostMethod {
        didSet {
            guard costMethod != oldValue else { return }
            defaults.set(costMethod.rawValue, forKey: Key.costMethod)
            recalculate()
        }
    }

    private enum Key {
        static let baseCurrency = "baseCurrency"
        static let costMethod = "costMethod"
        static let ignoredSplits = "ignoredSplits"
    }

    // MARK: Parts

    public let store: LibraryStore
    public let client: MarketClient
    @ObservationIgnored private let cache: MarketCache
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timing: MarketEngine.Timing

    @ObservationIgnored private var rates = RateTable()
    @ObservationIgnored private var positions: PositionLedger
    @ObservationIgnored private var cash = CashLedger(library: Library())
    @ObservationIgnored private var feed: (any MarketFeed)?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var recalculation: Task<Void, Never>?
    @ObservationIgnored private var historyBuild: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var cacheSaving: Task<Void, Never>?
    @ObservationIgnored private var matching: Task<Void, Never>?
    @ObservationIgnored private var hasUnsavedChanges = false
    /// What the price service said about each investment, so that undoing an edit does not lose it.
    @ObservationIgnored private var listings: [UUID: MarketClient.Listing] = [:]
    @ObservationIgnored private var unknownSymbols: Set<String> = []
    /// The user's own data while the sample is open.
    @ObservationIgnored private var own: (library: Library, prices: PriceBook, rates: RateTable)?

    public init(
        store: LibraryStore = LibraryStore(), cache: MarketCache = MarketCache(), client: MarketClient = MarketClient(),
        defaults: UserDefaults = .standard, timing: MarketEngine.Timing = .init()
    ) {
        self.store = store
        self.cache = cache
        self.client = client
        self.defaults = defaults
        self.timing = timing
        let currency = defaults.string(forKey: Key.baseCurrency) ?? Self.regionCurrency
        baseCurrency = currency
        costMethod = defaults.string(forKey: Key.costMethod).flatMap(CostMethod.init) ?? .average
        positions = PositionLedger(library: Library(), converter: Converter(rates: RateTable(), prices: PriceBook()), baseCurrency: currency)
    }

    /// The currency of the Mac's region, when the price services know it.
    private static var regionCurrency: String {
        let code = Locale.current.currency?.identifier ?? "EUR"
        return Currency.common.contains(code) ? code : "EUR"
    }

    // MARK: Opening and saving

    /// Loads what was saved and starts following prices.
    public func open() {
        do {
            library = try store.load()
        } catch {
            openProblem = error as? LibraryStore.Problem ?? .damaged
        }
        if let saved = cache.load() { (prices, rates) = saved }
        recalculate()
        followRealMarket()
    }

    /// Goes back to a backup, or starts empty with nil. An unreadable file is kept next to the new one.
    public func recover(from backup: LibraryStore.Backup?) throws {
        let restored = try backup.map { try LibraryStore.decode(Data(contentsOf: $0.url)) } ?? Library()
        if openProblem != nil {
            try store.setAsideDamagedFile()
            openProblem = nil
        }
        replace(with: restored)
        saveNow()
    }

    public func saveNow() {
        saving?.cancel()
        guard hasUnsavedChanges, openProblem == nil else { return }
        do {
            try store.save(own?.library ?? library)
            hasUnsavedChanges = false
            saveProblem = nil
        } catch {
            saveProblem = error.localizedDescription
        }
    }

    /// Writes everything that is still waiting to be written.
    public func close() {
        saveNow()
        cacheSaving?.cancel()
        if !isSample, !prices.quotes.isEmpty { try? cache.save(prices: prices, rates: rates) }
    }

    private func scheduleSave() {
        guard !isSample else { return }
        hasUnsavedChanges = true
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { saveNow() }
        }
    }

    private func scheduleCacheSave() {
        guard !isSample, cacheSaving == nil else { return }
        cacheSaving = Task {
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            cacheSaving = nil
            let (prices, rates, cache) = (prices, rates, cache)
            if !isSample { Task.detached(priority: .background) { try? cache.save(prices: prices, rates: rates) } }
        }
    }

    // MARK: Editing

    /// Changes the library. Returns how it was before, for undo, or nil when nothing changed.
    @discardableResult
    public func edit(_ change: (inout Library) -> Void) -> Library? {
        let before = library
        var copy = library
        change(&copy)
        guard copy != before else { return nil }
        replace(with: copy)
        return before
    }

    public func replace(with new: Library) {
        let before = library
        library = new
        for (id, listing) in listings { adopt(listing, for: id) }
        // A corrected ticker or ISIN is worth another try.
        unmatched = unmatched.filter { id in library.instrument(id).map { needsPrice($0) && $0 == before.instrument(id) } ?? false }
        recalculate()
        scheduleSave()
        updateDemand()
        matchInstruments()
    }

    public func ignoreSplit(_ split: MissingSplit) {
        let known = defaults.stringArray(forKey: Key.ignoredSplits) ?? []
        defaults.set(known + [split.id], forKey: Key.ignoredSplits)
        findMissingSplits()
    }

    // MARK: Sample

    public func showSample() {
        guard !isSample else { return }
        saveNow()
        own = (library, prices, rates)
        isSample = true
        matching?.cancel()
        library = SampleData.library()
        (prices, rates) = SampleData.market()
        recalculate()
        follow(SampleMarket(quotes: prices.quotes))
    }

    public func leaveSample() {
        guard let own else { return }
        self.own = nil
        isSample = false
        (library, prices, rates) = own
        recalculate()
        followRealMarket()
    }

    // MARK: Prices

    public func refreshPrices() {
        unknownSymbols = []
        unmatched = []
        matchInstruments()
        if let feed { Task { await feed.refresh() } }
    }

    private func followRealMarket() {
        let engine = MarketEngine(client: client, timing: timing)
        let (prices, rates) = (prices, rates)
        Task { await engine.seed(prices: prices, rates: rates) }
        follow(engine)
        matchInstruments()
    }

    private func follow(_ feed: any MarketFeed) {
        if let old = self.feed { Task { await old.stop() } }
        listener?.cancel()
        self.feed = feed
        status = .idle
        listener = Task { [weak self] in
            for await event in feed.events {
                guard !Task.isCancelled else { return }
                self?.handle(event)
            }
        }
        updateDemand()
    }

    private func updateDemand() {
        guard let feed else { return }
        let demand = library.isEmpty ? MarketDemand() : MarketDemand(library: library, positions: positions, baseCurrency: baseCurrency)
        Task { await feed.update(demand) }
    }

    private func handle(_ event: MarketEngine.Event) {
        switch event {
        case .quotes(let quotes):
            prices.quotes.merge(quotes) { $1 }
            lastUpdate = Date()
            updateValue()
            scheduleCacheSave()
        case .liveRates(let new):
            for (code, rate) in new { rates.setLive(code, perEuro: rate) }
            updateValue()
        case .listing(let symbol, let listing):
            prices.histories[symbol] = listing.history
            for instrument in library.instruments where instrument.quoteSymbol == symbol {
                listings[instrument.id] = listing
                if adopt(listing, for: instrument.id) { scheduleSave() }
            }
            scheduleRecalculation()
            scheduleCacheSave()
        case .dailyRates(let new):
            rates.merge(daily: new)
            scheduleRecalculation()
            scheduleCacheSave()
        case .unknown(let symbol):
            unknownSymbols.insert(symbol)
            matchInstruments()
        case .status(let new):
            status = new
            if new == .live || new == .polling { matchInstruments() }
        }
    }

    // MARK: Matching with price services

    private func needsPrice(_ instrument: Instrument) -> Bool {
        if instrument.isPricedByHand { return false }
        return instrument.quoteSymbol.map(unknownSymbols.contains) ?? true
    }

    /// Looks for a price for every investment that has none yet.
    private func matchInstruments() {
        guard !isSample, matching == nil else { return }
        let open = library.instruments.filter { needsPrice($0) && !unmatched.contains($0.id) }
        guard !open.isEmpty else { return }
        matching = Task {
            var isDone = true
            for instrument in open {
                do {
                    var wanted = instrument
                    if let symbol = wanted.quoteSymbol, unknownSymbols.contains(symbol) { wanted.quoteSymbol = nil }
                    let trades = library.transactions.filter { $0.instrumentID == instrument.id }
                    let listing = try await client.resolve(wanted, trades: trades, rates: rates)
                    guard !Task.isCancelled else { break }
                    if let listing {
                        unknownSymbols.remove(listing.symbol)
                        listings[instrument.id] = listing
                        prices.histories[listing.symbol] = listing.history
                        prices.quotes[listing.symbol] = listing.quote
                        adopt(listing, for: instrument.id)
                        recalculate()
                        scheduleSave()
                        updateDemand()
                    } else {
                        unmatched.insert(instrument.id)
                    }
                } catch {
                    // No connection, or the service wants a pause. The next change of status tries again.
                    isDone = false
                    break
                }
            }
            matching = nil
            // More may have been added in the meantime.
            if isDone, !Task.isCancelled { matchInstruments() }
        }
    }

    /// Fills in what the price service knows better. Anything the user typed stays.
    @discardableResult
    private func adopt(_ listing: MarketClient.Listing, for id: UUID) -> Bool {
        guard var instrument = library.instrument(id) else { return false }
        if needsPrice(instrument) { instrument.quoteSymbol = listing.symbol }
        guard instrument.quoteSymbol == listing.symbol else { return false }
        if let name = listing.name, !instrument.hasProperName { instrument.name = name }
        if instrument.symbol.isEmpty { instrument.symbol = listing.symbol.split(separator: ".").first.map(String.init) ?? listing.symbol }
        if instrument.exchange == nil, instrument.assetClass != .crypto { instrument.exchange = listing.exchange }
        if instrument.assetClass == .stock, let better = listing.assetClass { instrument.assetClass = better }
        // Until now it may only have been a guess, because the statement did not say.
        if instrument.currency != listing.quote.currency, instrument.assetClass != .crypto, instrument.manualPrices.isEmpty,
            !library.transactions.contains(where: { $0.instrumentID == id && $0.priceCurrency != nil }) {
            instrument.currency = listing.quote.currency
        }
        guard instrument != library.instrument(id) else { return false }
        library.upsert(instrument)
        return true
    }

    // MARK: Calculating

    private var converter: Converter { Converter(rates: rates, prices: prices) }

    /// What one unit of a currency or coin is worth in another one.
    public func rate(from source: String, to target: String, on day: Day? = nil) -> Double? {
        converter.rate(from: source, to: target, on: day)
    }

    private func recalculate() {
        recalculation?.cancel()
        recalculation = nil
        positions = PositionLedger(library: library, converter: converter, baseCurrency: baseCurrency, method: costMethod)
        cash = CashLedger(library: library)
        updateValue()
        buildHistory()
        findMissingSplits()
    }

    /// Histories arrive one after another. They are taken together instead of one by one.
    private func scheduleRecalculation() {
        guard recalculation == nil else { return }
        recalculation = Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { recalculate() }
        }
    }

    private func updateValue() {
        portfolio = Portfolio(library: library, positions: positions, cash: cash, converter: converter, baseCurrency: baseCurrency)
        if let last = history.last, last.day != Day(Date()), historyBuild == nil { buildHistory() }
    }

    private func buildHistory() {
        historyBuild?.cancel()
        let (library, positions, cash, converter, base) = (library, positions, cash, converter, baseCurrency)
        historyBuild = Task {
            let points = await Task.detached(priority: .userInitiated) {
                PortfolioHistory.build(
                    library: library, positions: positions, cash: cash, converter: converter, baseCurrency: base, today: Day(Date()))
            }.value
            guard !Task.isCancelled else { return }
            history = points
            historyBuild = nil
        }
    }

    private func findMissingSplits() {
        let ignored = Set(defaults.stringArray(forKey: Key.ignoredSplits) ?? [])
        missingSplits = MissingSplit.find(in: library, prices: prices).filter { !ignored.contains($0.id) }
    }

    // MARK: Charts

    /// The last day of the history, with what everything is worth right now.
    public var today: HistoryPoint? {
        guard var today = history.last else { return nil }
        today.investments = portfolio.investments
        today.cash = portfolio.cash
        return today
    }

    /// Daily values for a chart, up to this moment.
    public func points(_ range: ChartRange) -> [HistoryPoint] {
        guard let first = history.first, let last = today else { return [] }
        let skipped = range.start(before: last.day).map { max(0, first.day.distance(to: $0)) } ?? 0
        var points = Array(history.dropFirst(skipped))
        if points.isEmpty { points = [last] } else { points[points.count - 1] = last }
        return points.thinned(to: 400)
    }

    /// Daily prices of one investment, on today's scale when its shares were split.
    public func pricePoints(_ instrument: Instrument, _ range: ChartRange) -> [(day: Day, price: Double)] {
        let start = range.start(before: Day(Date())) ?? Day(.distantPast)
        let shown = instrument.shownCurrency(own: baseCurrency)
        guard let symbol = instrument.quoteSymbol, let history = prices.histories[symbol] else {
            let hasNoFeed = instrument.isPricedByHand || unmatched.contains(instrument.id)
            return hasNoFeed ? knownPrices(instrument, in: shown).filter { $0.day >= start } : []
        }
        var points = zip(history.closes.days, history.closes.values).filter { $0.0 >= start }.map { (day: $0, price: $1) }.thinned(to: 400)
        let converter = converter
        func convert(_ price: Double, _ day: Day?) -> Double {
            instrument.assetClass == .crypto ? price * (converter.rate(from: history.currency, to: shown, on: day) ?? 1) : price
        }
        for index in points.indices { points[index].price = convert(points[index].price, points[index].day) }
        if let quote = prices.quotes[symbol], quote.currency == history.currency {
            let day = Day(quote.time)
            if points.last?.day == day { points.removeLast() }
            if points.last.map({ $0.day < day }) ?? true { points.append((day, convert(quote.price, nil))) }
        }
        return points
    }

    /// Without a price feed, what was paid and what was entered by hand still make a chart.
    private func knownPrices(_ instrument: Instrument, in currency: String) -> [(day: Day, price: Double)] {
        var known: [Day: Double] = [:]
        func add(_ price: Decimal, _ code: String, _ date: Date) {
            let day = Day(date)
            if let rate = rate(from: code, to: currency, on: day) { known[day] = price.doubleValue * rate }
        }
        for transaction in library.transactions where transaction.instrumentID == instrument.id && (transaction.kind == .buy || transaction.kind == .sell) {
            if let price = transaction.price { add(price, transaction.priceCurrency ?? transaction.currency, transaction.date) }
        }
        for manual in instrument.isPricedByHand ? instrument.manualPrices : [] { add(manual.price, instrument.currency, manual.date) }
        return known.map { (day: $0.key, price: $0.value) }.sorted { $0.day < $1.day }
    }

    public struct KnownPrice: Equatable, Sendable {
        /// Nil when the investment did not trade yet on that day.
        public var amount: Decimal?
        public var currency: String
        /// False for the closing price of an earlier day.
        public var isNow: Bool
    }

    /// What one unit cost on a day, to offer it while a trade is typed in. Nil when no service was asked or could say.
    ///
    /// Coins trade in every currency, so their price is given in `currency`. Others say what they trade in.
    public func price(of instrument: Instrument, on day: Day, in currency: String) async throws -> KnownPrice? {
        guard let symbol = instrument.quoteSymbol else { return nil }
        let isNow = day >= Day(Date())
        var price: Double?
        var unit: String
        if isNow, let quote = prices.quotes[symbol] {
            (price, unit) = (quote.price, quote.currency)
        } else if !isNow, let history = prices.histories[symbol], let first = history.closes.first, first.day <= day {
            (price, unit) = (history.close(onOrBefore: day), history.currency)
        } else {
            guard !isSample else { return nil }
            let listing = try await client.listing(symbol, since: day)
            (price, unit) = (isNow ? listing.quote.price : listing.history.close(onOrBefore: day), listing.quote.currency)
        }
        if instrument.assetClass == .crypto, unit != currency {
            var rate = rate(from: unit, to: currency, on: isNow ? nil : day)
            if rate == nil, !isSample { rate = try await client.rate(from: unit, to: currency, on: isNow ? nil : day) }
            guard let rate else { return nil }
            (price, unit) = (price.map { $0 * rate }, currency)
        }
        return KnownPrice(amount: price.map { Decimal(measured: $0).rounded($0.priceDecimals) }, currency: unit, isNow: isNow)
    }

    // MARK: Accounts

    /// The part of a holding that sits in one account.
    public struct AccountHolding: Identifiable, Sendable {
        public var instrument: Instrument
        public var quantity: Decimal
        public var value: Double?
        public var gain: Double?
        public var gainRatio: Double?

        public var id: UUID { instrument.id }
    }

    public func holdings(in account: UUID) -> [AccountHolding] {
        portfolio.holdings.compactMap { holding in
            guard let share = holding.position.accounts[account], share.quantity > 0 else { return nil }
            let value = holding.value.map { $0 * (share.quantity / holding.position.quantity).doubleValue }
            let gain = holding.position.isCostKnown ? value.map { $0 - share.cost } : nil
            return AccountHolding(
                instrument: holding.instrument, quantity: share.quantity, value: value, gain: gain,
                gainRatio: share.cost > 0 ? gain.map { $0 / share.cost } : nil)
        }.sorted { ($0.value ?? 0) > ($1.value ?? 0) }
    }
}
