import Foundation
import Testing

@testable import FolioCore

@Suite struct ImportPlanTests {
    private let csv = """
        Date,Ticker,Type,Quantity,Price per share,Total Amount,Currency,FX Rate
        2025-01-02T08:00:00Z,,CASH TOP-UP,,,$500,USD,1.03
        2025-01-03T14:30:00Z,AAPL,BUY - MARKET,1,$240,$240,USD,1.03
        2025-01-03T14:30:00Z,AAPL,BUY - MARKET,1,$240,$240,USD,1.03
        """

    private func plan(_ text: String, _ library: Library, account: Account? = nil) throws -> ImportPlan {
        ImportPlan(statement: try parse(text), fileName: "a.csv", library: library, account: account, currency: "EUR")
    }

    @Test func importsIntoANewAccount() throws {
        var library = Library()
        let plan = try plan(csv, library)
        #expect(plan.isNewAccount)
        #expect(plan.newTransactionCount == 3)
        #expect(library.isEmpty)

        let record = plan.apply(to: &library)
        #expect(library.accounts.map(\.name) == ["Revolut Stocks"])
        #expect(library.accounts[0].currency == "USD")
        #expect(library.instruments.map(\.symbol) == ["AAPL"])
        #expect(library.transactions.allSatisfy { $0.importID == record.id })
        #expect(record.transactionCount == 3)
    }

    @Test func importingTwiceAddsNothing() throws {
        var library = Library()
        try plan(csv, library).apply(to: &library)
        let account = try #require(ImportPlan.suggestedAccount(for: parse(csv), in: library))
        let again = try plan(csv, library, account: account)
        #expect(again.duplicateCount == 3)
        #expect(!again.hasChanges)
    }

    @Test func anOverlappingFileAddsOnlyWhatIsNew() throws {
        var library = Library()
        try plan(csv, library).apply(to: &library)
        let longer = csv + "\n2025-01-03T14:30:00Z,AAPL,BUY - MARKET,1,$240,$240,USD,1.03\n2025-02-03T14:30:00Z,AAPL,SELL - MARKET,1,$250,$250,USD,1.03"
        let plan = try plan(longer, library, account: library.accounts[0])
        #expect(plan.duplicateCount == 3)
        #expect(plan.newTransactionCount == 2)
    }

    @Test func aRowTypedByHandIsRecognised() throws {
        var library = Library()
        let account = Account(name: "Mine", kind: .brokerage, currency: "USD")
        let apple = Instrument(assetClass: .stock, symbol: "AAPL", name: "Apple", currency: "USD", quoteSymbol: "AAPL")
        library.accounts = [account]
        library.instruments = [apple]
        library.transactions = [
            Transaction(
                accountID: account.id, instrumentID: apple.id, kind: .buy, date: at(2025, 1, 3, 12), quantity: 1, amount: 240, currency: "USD")
        ]
        let plan = try plan(csv, library, account: account)
        #expect(plan.duplicateCount == 1)
        #expect(plan.instruments.map(\.id) == [apple.id])
        #expect(plan.instruments[0].quoteSymbol == "AAPL")
    }

    @Test func undoingAnImportRemovesAllOfIt() throws {
        var library = Library()
        let record = try plan(csv, library).apply(to: &library)
        library.removeImport(record.id)
        #expect(library.isEmpty)
        #expect(library.instruments.isEmpty)
        #expect(library.imports.isEmpty)
    }

    @Test func undoKeepsAnAccountThatIsStillUsed() throws {
        var library = Library()
        let record = try plan(csv, library).apply(to: &library)
        let account = library.accounts[0]
        library.balances.append(BalanceEntry(accountID: account.id, date: Date(), amount: 5, currency: "USD"))
        library.removeImport(record.id)
        #expect(library.accounts == [account])
    }

    @Test func instrumentsAreMatchedAcrossApps() throws {
        var library = Library()
        // Revolut's CSV has no ISIN, Trading 212's does.
        try plan("""
            Date,Ticker,Type,Quantity,Price per share,Total Amount,Currency,FX Rate
            2025-01-03T14:30:00Z,VWCE,BUY - MARKET,1,€120,€120,EUR,1
            """, library).apply(to: &library)
        try plan("""
            Action,Time,ISIN,Ticker,Name,ID,No. of shares,Price / share,Currency (Price / share),Exchange rate,Total,Currency (Total)
            Market buy,2025-02-03 09:00:00,IE00BK5BQT80,VWCE,"Vanguard FTSE All-World UCITS ETF",EOF11112222,1,121,EUR,1,121,EUR
            """, library).apply(to: &library)
        #expect(library.instruments.count == 1)
        #expect(library.instruments[0].isin == "IE00BK5BQT80")
        #expect(library.instruments[0].name == "Vanguard FTSE All-World UCITS ETF")
        #expect(library.instruments[0].assetClass == .etf)
        #expect(library.accounts.count == 2)
    }

    @Test func anInvestmentWithoutANameShowsItsISIN() throws {
        var library = Library()
        try plan("""
            "Buy/Sell","TradeDate","ISIN","Quantity","TradePrice","TradeMoney","CurrencyPrimary","IBCommission","IBCommissionCurrency"
            "BUY","20230522","US9220427424","95","93.78","8909.1","USD","-1","USD"
            """, library).apply(to: &library)
        #expect(library.instruments.map(\.name) == ["US9220427424"])
    }

    @Test func theSameTickerInAnotherCurrencyIsSomethingElse() throws {
        var library = Library()
        for currency in ["$|USD", "€|EUR"].map({ $0.split(separator: "|") }) {
            try plan("""
                Date,Ticker,Type,Quantity,Price per share,Total Amount,Currency,FX Rate
                2025-01-03T14:30:00Z,ABC,BUY - MARKET,1,\(currency[0])120,\(currency[0])120,\(currency[1]),1
                """, library).apply(to: &library)
        }
        #expect(library.instruments.map(\.currency) == ["USD", "EUR"])
    }

    @Test func coinsArePricedInDollarsWhateverTheyWerePaidWith() throws {
        var library = Library()
        try plan("""
            Symbol,Type,Quantity,Price,Value,Fees,Date
            UNI,Buy,1,€5.00,€5.00,€0.05,"Jan 5, 2024, 10:10:57 PM"
            """, library).apply(to: &library)
        #expect(library.instruments[0].quoteSymbol == "UNI7083-USD")
        #expect(library.instruments[0].currency == "USD")
        #expect(library.instruments[0].name == "Uniswap")
        #expect(library.accounts[0].currency == "EUR")
    }

    @Test func holdingsFromBeforeTheStatementAreOffered() throws {
        let statement = try parsePDF("""
            Trading 212 Activity Statement
            VWCE IE00BK5BQT80 EUR 3.5 146.94 147.32 1.33 1 515.62 0.68
            2026-01-06 08:04:56 VWCE IE00BK5BQT80 EUR 44501427001 Buy 0.5 147.12 73.56 Market OTC Regular 1 EUR - - - 73.56 -
            """)
        var library = Library()
        let plan = ImportPlan(statement: statement, fileName: "a.pdf", library: library, account: nil, currency: "EUR")
        #expect(plan.gaps.map(\.missing) == [3])
        plan.apply(to: &library)
        let opening = try #require(library.transactions.first { $0.kind == .transferIn })
        #expect(opening.quantity == 3)
        #expect(opening.amount == d("440.82"))
        #expect(opening.date < at(2026, 1, 6))

        // The next statement continues from there, so nothing is missing any more.
        let next = try parsePDF("""
            Trading 212 Activity Statement
            VWCE IE00BK5BQT80 EUR 4 146.94 147.32 1.33 1 515.62 0.68
            2026-02-06 08:04:56 VWCE IE00BK5BQT80 EUR 44501427002 Buy 0.5 147.12 73.56 Market OTC Regular 1 EUR - - - 73.56 -
            """)
        #expect(ImportPlan(statement: next, fileName: "b.pdf", library: library, account: library.accounts[0], currency: "EUR").gaps.isEmpty)
    }

    @Test func balancesAreNotRepeated() throws {
        let text = """
            Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
            TOPUP,Current,2025-01-01 10:00:00,2025-01-01 10:00:05,Payment,100.00,0.00,EUR,COMPLETED,100.00
            """
        var library = Library()
        try plan(text, library).apply(to: &library)
        let again = try plan(text + "\nCARD_PAYMENT,Current,2025-01-05 10:00:00,2025-01-05 10:00:05,Shop,-10.00,0.00,EUR,COMPLETED,90.00", library, account: library.accounts[0])
        #expect(again.balances.map(\.amount) == [90])
        #expect(again.knownBalances == 1)
    }

    @Test func theRightOneOfTwoAccountsIsSuggested() throws {
        var library = Library()
        try plan(csv, library).apply(to: &library)
        let other = "Date,Ticker,Type,Quantity,Price per share,Total Amount,Currency,FX Rate\n2025-05-02T08:00:00Z,,CASH TOP-UP,,,$7,USD,1.03"
        try plan(other, library).apply(to: &library)
        #expect(library.accounts.map(\.name) == ["Revolut Stocks", "Revolut Stocks 2"])
        #expect(try ImportPlan.suggestedAccount(for: parse(other), in: library)?.name == "Revolut Stocks 2")
        #expect(try ImportPlan.suggestedAccount(for: parse(csv), in: library)?.name == "Revolut Stocks")
    }

    @Test func aFullStatementTakesOverTheCash() throws {
        var library = Library()
        let account = Account(name: "Mine", kind: .brokerage, currency: "USD", cashPolicy: .enteredBalances)
        library.accounts = [account]
        try plan(csv, library, account: account).apply(to: &library)
        #expect(library.accounts[0].cashPolicy == .followsTransactions)
        #expect(CashLedger(library: library).amounts.values.first == 20)
    }
}
