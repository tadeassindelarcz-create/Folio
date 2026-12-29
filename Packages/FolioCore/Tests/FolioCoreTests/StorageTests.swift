import Foundation
import Testing

@testable import FolioCore

@Suite struct StorageTests {
    private let store = LibraryStore(folder: FileManager.default.temporaryDirectory.appending(path: "Folio-\(UUID())"))

    private var library: Library {
        var world = World()
        world.add(.buy, world.fund, day: 3, "0.1", amount: "10.10", fee: "0.3")
        world.library.transactions[0].note = "Přikoupeno, \"levně\""
        return world.library
    }

    @Test func startsEmpty() throws {
        #expect(try store.load() == Library())
        #expect(store.backups.isEmpty)
    }

    @Test func savesAndLoadsEverythingExactly() throws {
        try store.save(library)
        let saved = library
        try store.save(saved)
        #expect(try store.load() == saved)
        #expect(try String(contentsOf: store.file, encoding: .utf8).contains("\"10.1\""))
        let mode = try FileManager.default.attributesOfItem(atPath: store.file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test func keepsOneBackupADayAndNotForever() throws {
        var library = library
        for day in 0..<40 {
            for _ in 0..<2 {
                library.accounts[0].name = "Day \(day)"
                try store.save(library, now: at(2025, 1, 1).addingTimeInterval(Double(day) * 86_400))
            }
        }
        #expect(store.backups.count == LibraryStore.backupLimit)
        // The copy of a day shows how things stood before that day's changes.
        let newest = try #require(store.backups.first)
        #expect(newest.day == Day(at(2025, 1, 1)).advanced(by: 39))
        #expect(try LibraryStore.decode(Data(contentsOf: newest.url)).accounts[0].name == "Day 38")
    }

    @Test func aDamagedFileIsReportedAndKept() throws {
        try store.save(library)
        try Data("{\"version\":1,\"accounts\":[{".utf8).write(to: store.file)
        #expect(throws: LibraryStore.Problem.damaged) { try store.load() }
        let kept = try store.setAsideDamagedFile()
        #expect(FileManager.default.fileExists(atPath: kept.path))
        #expect(try store.load().isEmpty)
    }

    @Test func aFileFromANewerVersionIsLeftAlone() throws {
        #expect(throws: LibraryStore.Problem.newer) { try LibraryStore.decode(Data("{\"version\":99,\"holdings\":[]}".utf8)) }
    }

    @Test func thePriceCacheSurvivesARestart() throws {
        let cache = MarketCache(file: store.folder.appending(path: "Market.json"))
        #expect(cache.load() == nil)
        var prices = PriceBook()
        prices.quotes["AAPL"] = Quote(price: 200.5, currency: "USD", time: at(2025, 1, 1))
        prices.histories["AAPL"] = PriceHistory(currency: "USD", closes: DaySeries([(Day(index: 5), 1)]), fetched: at(2025, 1, 1))
        var rates = RateTable()
        rates.merge(daily: ["USD": DaySeries([(Day(index: 5), 1.1)])])
        try cache.save(prices: prices, rates: rates)
        let loaded = try #require(cache.load())
        #expect(loaded.prices == prices)
        #expect(loaded.rates == rates)
    }

    @Test func theExportCanBeImportedAgain() throws {
        var world = World()
        world.add(.deposit, nil, day: 1, "0", amount: "1000")
        world.add(.buy, world.fund, day: 3, "1.5", amount: "150", fee: "1")
        world.add(.dividend, world.fund, day: 4, "0", amount: "3")
        world.add(.sell, world.fund, day: 5, "0.5", amount: "60", fee: "1")
        let sheet = try #require(document(TransactionExport.csv(world.library)).sheets.first)
        let mapping = ColumnMapping.guess(for: sheet)
        #expect(mapping.problem == nil)
        let statement = mapping.read(sheet, assumedCurrency: nil)
        #expect(statement.kinds == [.deposit, .buy, .dividend, .sell])
        #expect(statement.entries.map(\.amount) == [1000, 150, 3, 60])
        #expect(statement.entries.map(\.fee) == [0, 1, 0, 1])
        #expect(statement.entries.map(\.date) == world.library.transactions.map(\.date))
        #expect(statement.skipped.isEmpty)
    }
}
