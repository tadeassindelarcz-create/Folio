import Foundation
import Testing

@testable import FolioCore

@Suite struct RevolutTests {
    @Test func stocksCSV() throws {
        let statement = try parse("""
            Date,Ticker,Type,Quantity,Price per share,Total Amount,Currency,FX Rate
            2025-01-02T08:00:00.123456Z,,CASH TOP-UP,,,$500,USD,1.0300
            2025-01-03T14:30:00.500Z,AAPL,BUY - MARKET,2,$243.50,$488.10,USD,1.0300
            2025-02-10T09:00:00Z,AAPL,DIVIDEND,,,$0.43,USD,1.0350
            2025-02-10T09:00:00Z,AAPL,DIVIDEND TAX (CORRECTION),,,-$0.06,USD,1.0350
            2025-03-03T00:10:00Z,,CUSTODY FEE,,,-$0.15,USD,1.0400
            2025-04-01T15:00:00Z,AAPL,SELL - LIMIT,"0,5",$222.00,$110.80,USD,1.0800
            2025-05-01T07:00:00Z,,TRANSFER FROM REVOLUT TRADING LTD TO REVOLUT SECURITIES EUROPE UAB,,,$0,USD,1.0800
            2025-06-01T07:00:00Z,AAPL,STOCK SPLIT,4.5,,$0,USD,1.0800
            2025-06-02T10:00:00Z,,CASH WITHDRAWAL,,,-$50,USD,1.0800
            """)
        #expect(statement.source == .revolutStocks)
        #expect(statement.kinds == [.deposit, .buy, .dividend, .tax, .fee, .sell, .split, .withdrawal])
        #expect(statement.holdings == ["AAPL": 6])
        #expect(statement.skipped.isEmpty)
        #expect(!statement.needsCurrency)
        // 500 − 488.10 + 0.43 − 0.06 − 0.15 + 110.80 − 50
        #expect(statement.cash("USD") == d("72.92"))
    }

    @Test func stocksPDF() throws {
        let statement = try parsePDF("""
            Account Statement Generated on the 01 Jun 2026
            Revolut Securities Europe UAB
            Period 01 May 2026 - 31 May 2026
            EUR Account summary
            Cash value* €20 €104.93
            EUR Portfolio breakdown
            Symbol Company ISIN Quantity Price Value % of Portfolio
            VWCE Vanguard FTSE All-World UCITS ETF IE00BK5BQT80 0.75 €140 €105 60%
            USD Account summary
            Cash value* US$0 US$8.50
            USD Transactions
            Date Symbol Type Quantity Price Side Value Fees Commission
            04 May 2026 10:00:00 GMT KO Dividend US$8.50 US$0 US$0
            EUR Transactions
            Date Symbol Type Quantity Price Side Value Fees Commission
            02 May 2026 08:15:00 GMT Cash top-up €50 €0 €0
            11 May 2026 13:45:00 GMT VWCE Trade - Market 0.25 €140 Sell €35 €0.05 €0.02
            """)
        #expect(statement.kinds == [.deposit, .dividend, .sell])
        #expect(statement.cash("EUR") == d("84.93"))
        #expect(statement.cash("USD") == d("8.5"))
        let sale = try statement.first(.sell)
        #expect(sale.instrument?.isin == "IE00BK5BQT80")
        #expect(sale.instrument?.assetClass == .etf)
        #expect(sale.fee == d("0.07"))
        #expect(statement.closingPositions.map(\.quantity) == [d("0.75")])
        // Opening and closing cash for both currencies
        #expect(statement.balances.count == 4)
        #expect(statement.balances.last { $0.currency == "EUR" }?.amount == d("104.93"))
    }

    @Test func profitReportGetsAdvice() {
        #expect(throws: ImportError.self) {
            try parse("Date acquired,Date sold,Symbol,Quantity,Cost basis,Gross proceeds\n2024-01-01,2024-02-01,AAPL,1,1,2")
        }
    }

    @Test func crypto() throws {
        let statement = try parse("""
            Symbol,Type,Quantity,Price,Value,Fees,Date
            BTC,Buy,0.0100,"€40,000.00",€400.00,€3.96,"Jan 5, 2024, 10:10:57 PM"
            BTC,Send,0.0020,"€42,000.00",€84.00,€0.00,"Feb 1, 2024, 9:00:00 AM"
            ETH,Staking reward,0.0005,,,,"Feb 3, 2024, 9:00:00 AM"
            ETH,Stake,0.0005,,,,"Feb 4, 2024, 9:00:00 AM"
            BTC,Sell,0.0030,"€45,000.00",€135.00,€1.34,"Mar 1, 2024, 12:05:00 AM"
            """)
        #expect(statement.source == .revolutCrypto)
        #expect(statement.kinds == [.buy, .transferOut, .reward, .sell])
        #expect(statement.holdings == ["BTC": d("0.005"), "ETH": d("0.0005")])
        #expect(statement.entries[0].date == at(2024, 1, 5, 22, 10, 57))
        #expect(statement.entries[3].date == at(2024, 3, 1, 0, 5))
        #expect(statement.entries[0].fee == d("3.96"))
        #expect(statement.entries.allSatisfy { $0.instrument?.assetClass == .crypto })
    }

    @Test func accountKeepsOnlyBalances() throws {
        let statement = try parse("""
            Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
            TOPUP,Current,2025-01-01 10:00:00,2025-01-01 10:00:05,Payment from X,100.00,0.00,EUR,COMPLETED,100.00
            CARD_PAYMENT,Current,2025-01-02 11:00:00,2025-01-02 13:00:00,Shop,-20.00,0.00,EUR,COMPLETED,80.00
            CARD_PAYMENT,Current,2025-01-02 12:00:00,2025-01-02 14:00:00,Shop,-5.50,0.00,EUR,COMPLETED,74.50
            CARD_PAYMENT,Current,2025-01-03 12:00:00,,Shop,-5.00,0.00,EUR,PENDING,
            TRANSFER,Savings,2025-01-02 09:00:00,2025-01-02 09:00:00,To pocket,30.00,0.00,EUR,COMPLETED,30.00
            """)
        #expect(statement.source == .revolutAccount)
        #expect(statement.accountKind == .bank)
        #expect(statement.entries.isEmpty)
        #expect(statement.balances.map(\.amount) == [100, 30, d("74.50")])
        #expect(statement.balances.map(\.pocket) == ["Current", "Savings", "Current"])
    }

    @Test func accountInAnotherLanguage() throws {
        let statement = try parse("""
            Typ,Produkt,Datum zahájení,Datum dokončení,Popis,Částka,Poplatek,Měna,State,Zůstatek
            Dobití,Běžný,2025-01-01 10:00:00,2025-01-01 10:00:05,Platba,2500.00,0.00,CZK,DOKONČENO,2500.00
            """)
        #expect(statement.source == .revolutAccount)
        #expect(statement.balances.first?.currency == "CZK")
    }

    @Test func flexibleFunds() throws {
        let statement = try parse("""
            Date,Description,"Value, EUR",Price per share,Quantity of shares
            "Mar 1, 2025, 9:00:00 AM",BUY EUR Class R IE000AZVL3K0,200.00,1.00,200.00
            "Mar 2, 2025, 2:00:00 AM",Interest PAID EUR Class R IE000AZVL3K0,0.02,,
            "Mar 2, 2025, 2:00:01 AM",Service Fee Charged EUR Class IE000AZVL3K0,-0.01,,
            "Mar 3, 2025, 9:00:00 AM",SELL EUR Class R IE000AZVL3K0,-50.00,1.00,-50.00
            """)
        #expect(statement.source == .revolutSavings)
        #expect(statement.kinds == [.buy, .dividend, .fee, .sell])
        #expect(statement.holdings == ["Flexible EUR": 150])
        #expect(statement.entries[0].instrument?.isin == "IE000AZVL3K0")
    }

    /// Returns that go back into the fund have a row for the return, one for where it went and one for the purchase.
    @Test func flexibleFundsWithReinvestedReturns() throws {
        let statement = try parse("""
            Date,Description,"Value, EUR",Price per share,Quantity of shares
            "03.03.2025, 09:00:00",BUY EUR Class R IE000AZVL3K0,"1.600,00",1.00,"1.600"
            "04.03.2025, 02:00:00",Return PAID EUR Class R IE000AZVL3K0,"0,12",,
            "04.03.2025, 02:00:01",Service Fee Charged EUR Class R IE000AZVL3K0,"-0,02",,
            "04.03.2025, 02:00:02",Return Reinvested Class R EUR IE000AZVL3K0,"-0,10",,
            "04.03.2025, 02:00:03",BUY EUR Class R IE000AZVL3K0,"0,10",1.00,"0,10"
            "05.03.2025, 02:00:00",Return WITHDRAWN EUR Class R IE000AZVL3K0,"-0,11",,
            """)
        #expect(statement.kinds == [.buy, .dividend, .fee, .buy])
        #expect(statement.holdings == ["Flexible EUR": d("1600.1")])
        #expect(statement.entries.map(\.amount) == [1600, d("0.12"), d("0.02"), d("0.1")])
        #expect(statement.entries.first?.date == at(2025, 3, 3, 9))
        #expect(statement.skipped.isEmpty)
    }

    @Test func flexibleFundsInDollars() throws {
        let statement = try parse("""
            Date,Description,"Value, USD","Value, EUR",FX Rate,Price per share,Quantity of shares
            "Mar 1, 2025, 9:00:00 AM",BUY USD Class R IE000H9J0QX4,200.00,185.00,1.0811,1.00,200.00
            """)
        #expect(statement.entries.map(\.amount) == [200])
        #expect(statement.entries.first?.currency == "USD")
    }
}

@Suite struct Trading212Tests {
    static let csv = """
        Action,Time,ISIN,Ticker,Name,Notes,ID,No. of shares,Price / share,Currency (Price / share),Exchange rate,Result,Currency (Result),Total,Currency (Total),Withholding tax,Currency (Withholding tax),Currency conversion from amount,Currency (Currency conversion from amount),Currency conversion to amount,Currency (Currency conversion to amount),Currency conversion fee,Currency (Currency conversion fee)
        Deposit,2025-01-02 08:00:00,,,,"Bank Transfer",a1,,,,,,,1000.00,"EUR",,,,,,,,
        Market buy,2025-01-03 09:00:00.123,GB00B10RZP78,ULVR,"Unilever",,EOF11112222,5,4500.00,GBX,0.01,,,273.41,"EUR",,,,,,,0.41,"EUR"
        Limit sell,2025-02-03 09:00:00,GB00B10RZP78,ULVR,"Unilever",,EOF11112223,2,4600.00,GBX,0.01,3.00,"EUR",110.63,"EUR",,,,,,,0.17,"EUR"
        Dividend (Dividend),2025-03-03 09:00:00,GB00B10RZP78,ULVR,"Unilever",,,3,0.40,GBX,Not available,,,1.43,"EUR",0.00,GBX,,,,,,
        Interest on cash,2025-03-04 02:00:00,,,,"Interest on cash",b2,,,,,,,0.55,"EUR",,,,,,,,
        Currency conversion,2025-03-05 02:00:00,,,,"0.92 EUR = 1.00 USD",b3,,,,,,,,,,,92.00,"EUR",100.00,"USD",,
        Card debit,2025-03-06 02:00:00,,,,"Shop",b4,,,,,,,-12.00,"EUR",,,,,,,,
        Stock split close,2025-04-01 07:00:00,GB00B10RZP78,ULVR,"Unilever",,EOF11112224,3,1,GBX,,,,1,"EUR",,,,,,,,
        Stock split open,2025-04-01 07:00:00,GB00B10RZP78,ULVR,"Unilever",,EOF11112225,6,1,GBX,,,,1,"EUR",,,,,,,,
        """

    @Test func history() throws {
        let statement = try parse(Self.csv)
        #expect(statement.source == .trading212)
        #expect(statement.kinds == [.deposit, .buy, .sell, .dividend, .interest, .withdrawal, .deposit, .withdrawal, .split])
        #expect(statement.holdings == ["ULVR": 6])
        let purchase = try statement.first(.buy)
        #expect(purchase.price == 45)
        #expect(purchase.priceCurrency == "GBP")
        #expect(purchase.amount == 273)
        #expect(purchase.fee == d("0.41"))
        #expect(purchase.externalID == "11112222")
        // 1000 − 273.41 + 110.63 + 1.43 + 0.55 − 92 − 12
        #expect(statement.cash("EUR") == d("735.20"))
        #expect(statement.cash("USD") == 100)
    }

    /// The layout since 2024: times in UTC, more kinds of rows, and splits as the position before and after.
    @Test func newerHistory() throws {
        let statement = try parse("""
            Action,Time (UTC),ISIN,Ticker,Name,Notes,ID,No. of shares,Price / share,Currency (Price / share),Exchange rate,Result,Currency (Result),Total,Currency (Total),Stamp duty (EUR),Transaction fee,Currency (Transaction fee)
            Limit buy,2025-01-03T09:00:00.123+00:00,US0000000101,AAA,"Alpha",,EOF11110001,10,5.00,USD,1.10,,,45.95,"EUR",0.20,0.30,"EUR"
            Card credit,2025-01-04T09:00:00.000+00:00,,,,"Shop",c1,,,,,,,3.00,"EUR",,,
            Custom stock distribution,2025-01-05T09:00:00.000+00:00,US0000000119,BBB,"Beta",,EOF11110002,2,,,,,,0.00,"EUR",,,
            Spin off,2025-01-06T09:00:00.000+00:00,US0000000127,CCC,"Gamma",,EOF11110003,1,,,,,,0.00,"EUR",,,
            Stock split open,2025-02-03T07:00:00.009+00:00,US0000000101,AAA,"Alpha",,EOF11110005,5,10.00,USD,,0.00,"EUR",45.00,"EUR",,,
            Stock split close,2025-02-03T07:00:00.750+00:00,US0000000101,AAA,"Alpha",,EOF11110004,10,5.00,USD,,0.00,"EUR",45.00,"EUR",,,
            Stock split close,2025-03-03T07:00:00.000+00:00,US0000000119,BBB,"Beta",,EOF11110006,2,20.00,USD,,0.00,"EUR",36.00,"EUR",,,
            Stock split open,2025-03-03T07:00:01.000+00:00,US0000000135,BBB,"Beta",,EOF11110007,1,40.00,USD,,0.00,"EUR",36.00,"EUR",,,
            Stock split close,2025-04-01T07:00:00.000+00:00,US0000000127,CCC,"Gamma",,EOF11110008,1,20.00,USD,,0.00,"EUR",18.00,"EUR",,,
            """)
        #expect(statement.kinds == [.buy, .deposit, .transferIn, .transferIn, .split, .sell, .buy])
        #expect(statement.holdings == ["AAA": 5, "BBB": 1, "CCC": 1])
        let purchase = statement.entries[0]
        #expect(purchase.date.timeIntervalSince(at(2025, 1, 3, 9)) < 1)
        #expect(purchase.fee == d("0.5"))
        #expect(purchase.amount == d("45.45"))
        // A new number means other shares, taken over at the same value.
        #expect(statement.entries.suffix(2).map(\.instrument?.isin) == ["US0000000119", "US0000000135"])
        #expect(statement.entries.suffix(2).map(\.amount) == [36, 36])
        #expect(statement.skipped.map(\.reason) == ["Only one half of the split is in this file"])
    }

    @Test func historyOfCashAlone() throws {
        let statement = try parse("""
            Action,Time,Notes,ID,Total,Currency (Total)
            Deposit,2025-01-02 08:00:00,"Bank Transfer",a1,1000.00,"EUR"
            Spending cashback,2025-01-03 08:00:00,,a2,0.50,"EUR"
            Card debit,2025-01-04 08:00:00,"Shop",a3,-20.00,"EUR"
            """)
        #expect(statement.source == .trading212)
        #expect(statement.kinds == [.deposit, .deposit, .withdrawal])
        #expect(statement.cash("EUR") == d("980.5"))
    }

    @Test func activityStatementWithTaxesAndCash() throws {
        let statement = try parsePDF("""
            Trading 212 Invest Trading 212 CFD
            Aktivitätsauszug
            Erstellt am 8. Januar 2026, über von 06.01.2026 22:00 (UTC) bis 07.01.2026 21:59 (UTC).
            Invest-Konto - ausgeführte Aufträge
            2026-01-07 09:04:56 VWCE IE00BK5BQT80 EUR 44501427002 Verkaufen 0.25 148.00 37.00 Market OTC Reguläre Zeiten 1 EUR - - 0.22 37.00 -0.06
            Invest-Konto - Barmittelübersicht
            EUR barmittel 12.5 12.5
            USD barmittel 3 2.6
            Invest-Konto - Transaktionen und Dividenden
            2026-01-07 01:32:07 Kartenkauf EUR -57.35 - - -57.35
            2026-01-07 02:10:10 Verzinsung von Geld EUR 1.79 -0.47 €-0.47 1.32
            KO US1912161007 USD US 10 2026-01-07 0.51 5.10 15% 0.77 1.17 EUR 3.70
            CFD-Konto - Barmittelübersicht
            EUR barmittel 0
            """)
        #expect(statement.kinds == [.interest, .sell, .dividend] || statement.kinds == [.interest, .dividend, .sell])
        #expect(try statement.first(.interest).amount == d("1.79"))
        #expect(try statement.first(.interest).tax == d("0.47"))
        #expect(try statement.first(.sell).tax == d("0.06"))
        #expect(try statement.first(.dividend).amount == d("3.7"))
        #expect(statement.balances.count == 2)
        #expect(statement.balances.first { $0.currency == "EUR" }?.amount == d("12.5"))
    }

    @Test func activityStatementPDF() throws {
        let statement = try parsePDF("""
            Trading 212 Activity Statement
            VWCE IE00BK5BQT80 EUR 3.5 146.94000093 147.32 1.33 1 515.62 0.68
            2026-01-06 08:04:56 VWCE IE00BK5BQT80 EUR 44501427001 Kaufen 0.5 147.12 73.56 Market OTC Reguläre Zeiten 1 EUR - - - 73.56 -
            2026-01-07 09:04:56 VWCE IE00BK5BQT80 EUR 44501427002 Sell 0.25 148.00 37.00 Market OTC Regular hours 1 EUR - - 0.22 37.00 -
            """)
        #expect(statement.kinds == [.buy, .sell])
        #expect(statement.closingPositions.first?.quantity == d("3.5"))
        // The CSV writes the same order as EOF44501427001.
        #expect(statement.entries[0].externalID == Trading212Parser.reference("EOF44501427001"))
    }
}

@Suite struct XTBTests {
    @Test func cashOperationsCSV() throws {
        let statement = try parse("""
            ID;Type;Time;Symbol;Comment;Amount
            101;Deposit;02.01.2025 09:00:00;;Bank deposit;1000
            102;Stocks/ETF purchase;03.01.2025 10:00:00;SPYL.DE;OPEN BUY 3/3.5 @ 40.20;-120.6
            103;Ações/ETF compra;03.01.2025 10:00:00;SPYL.DE;OPEN BUY 0.5/3.5 @ 40.20;-20.1
            104;Stocks/ETF sale;03.02.2025 11:00:00;SPYL.DE;CLOSE BUY 1/3.5 @ 42.00;42
            105;DIVIDENT;03.03.2025 12:00:00;KO.US;KO.US USD 0.4850/ SHR;1.75
            106;Withholding tax;03.03.2025 12:00:00;KO.US;KO.US USD WHT 15%;-0.26
            107;Swap;04.03.2025 01:00:00;GOLD;Swap of position #1;-0.10
            108;Profit/Loss (FX/CFD);04.03.2025 02:00:00;EURUSD;Profit of position #2;2.10
            """, name: "EUR_1234567_2025.csv")
        #expect(statement.source == .xtb)
        #expect(statement.currency == "EUR")
        #expect(statement.holdings == ["SPYL": d("2.5")])
        #expect(statement.entries[1].instrument?.exchangeSuffix == ".DE")
        #expect(statement.kinds == [.deposit, .buy, .buy, .sell, .dividend, .tax, .fee, .interest])
        #expect(statement.skipped.isEmpty)
        #expect(statement.entries.reduce(0) { $0 + ($1.amount ?? 0) * ([.buy, .tax, .fee].contains($1.kind) ? -1 : 1) } == d("904.79"))
    }

    @Test func currencyIsAskedForWhenUnknown() throws {
        let statement = try parse("ID;Type;Time;Symbol;Comment;Amount\n1;Deposit;02.01.2025 09:00:00;;x;10")
        #expect(statement.needsCurrency)
    }

    @Test func excelReport() throws {
        let statement = try StatementImporter.parse(StatementDocument.read(fileName: "report.xlsx", data: fixture("xtb.xlsx")))
        #expect(statement.source == .xtb)
        #expect(statement.currency == "EUR")
        #expect(statement.holdings == ["SPYL": d("2.5")])
        #expect(statement.entries.first?.date == at(2025, 1, 2, 9, 15))
        #expect(statement.entries.last?.kind == .interest)
    }
}

@Suite struct InteractiveBrokersTests {
    @Test func activityStatement() throws {
        let statement = try parse("""
            Statement,Header,Field Name,Field Value
            Statement,Data,BrokerName,Interactive Brokers Ireland Limited
            Statement,Data,Period,"January 1, 2025 - December 31, 2025"
            Account Information,Header,Field Name,Field Value
            Account Information,Data,Base Currency,EUR
            Open Positions,Header,DataDiscriminator,Asset Category,Currency,Symbol,Quantity,Mult,Cost Price,Cost Basis,Close Price,Value,Unrealized P/L,Code
            Open Positions,Data,Summary,Stocks,USD,MSFT,8,1,400.1,3200.8,430,3440,239.2,
            Open Positions,Total,,Stocks,USD,,,,,3200.8,,3440,239.2,
            Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Quantity,T. Price,C. Price,Proceeds,Comm/Fee,Basis,Realized P/L,MTM P/L,Code
            Trades,Data,Order,Stocks,USD,MSFT,"2025-02-03, 10:30:00",10,400,401,-4000,-1,4001,0,10,O
            Trades,Data,Trade,Stocks,USD,MSFT,"2025-02-03, 10:30:00",10,400,401,-4000,-1,4001,0,10,O
            Trades,Data,Order,Stocks,USD,MSFT,"2025-05-05, 11:00:00",-2,420,421,840,-1.02,-800.2,38.78,-2,C
            Trades,SubTotal,,Stocks,USD,MSFT,,8,,,-3160,-2.02,,,,
            Trades,Data,Order,Equity and Index Options,USD,MSFT 20JUN25 400 C,"2025-05-05, 11:00:00",-1,4,4,400,-1,0,0,0,O
            Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Quantity,T. Price,,Proceeds,Comm in EUR,,,MTM in EUR,Code
            Trades,Data,Order,Forex,USD,EUR.USD,"2025-02-01, 09:00:00","-4,000",1.04,,4160,-1.9,,,0,
            Dividends,Header,Currency,Date,Description,Amount
            Dividends,Data,USD,2025-03-13,MSFT(US5949181045) Cash Dividend USD 0.83 per Share (Ordinary Dividend),8.3
            Dividends,Data,Total,,,8.3
            Withholding Tax,Header,Currency,Date,Description,Amount,Code
            Withholding Tax,Data,USD,2025-03-13,MSFT(US5949181045) Cash Dividend USD 0.83 per Share - US Tax,-1.25,
            Deposits & Withdrawals,Header,Currency,Settle Date,Description,Amount
            Deposits & Withdrawals,Data,EUR,2025-01-15,Electronic Fund Transfer,5000
            Cash Report,Header,Currency Summary,Currency,Total,Securities,Futures,
            Cash Report,Data,Ending Cash,Base Currency Summary,1900,1900,0,
            Cash Report,Data,Ending Cash,USD,1005.03,1005.03,0,
            Financial Instrument Information,Header,Asset Category,Symbol,Description,Conid,Security ID,Underlying,Listing Exch,Multiplier,Type,Code
            Financial Instrument Information,Data,Stocks,MSFT,MICROSOFT CORP,272093,US5949181045,MSFT,NASDAQ,1,COMMON,
            """)
        #expect(statement.source == .interactiveBrokers)
        #expect(statement.currency == "EUR")
        #expect(statement.holdings == ["MSFT": 8])
        #expect(statement.closingPositions.first?.quantity == 8)
        let purchase = try statement.first(.buy)
        #expect(purchase.instrument?.name == "Microsoft Corp")
        #expect(purchase.instrument?.isin == "US5949181045")
        #expect(purchase.instrument?.exchangeSuffix == "")
        #expect(purchase.amount == 4000)
        #expect(purchase.fee == 1)
        #expect(statement.skipped.count == 1)
        // 4160 − 4001 + 838.98 + 8.3 − 1.25
        #expect(statement.cash("USD") == d("1005.03"))
        // 5000 − 4000 − 1.9
        #expect(statement.cash("EUR") == d("998.1"))
        #expect(statement.balances.map(\.amount) == [d("1005.03")])
        #expect(statement.periodEnd.map { Day($0) } == Day(year: 2025, month: 12, day: 31))
    }

    @Test func splitsAndSpinoffs() throws {
        let statement = try parse("""
            Statement,Header,Field Name,Field Value
            Statement,Data,Period,"June 1, 2024 - June 30, 2024"
            Corporate Actions,Header,Asset Category,Currency,Report Date,Date/Time,Description,Quantity,Proceeds,Value,Realized P/L,Code
            Corporate Actions,Data,Stocks,USD,2024-06-10,"2024-06-07, 20:25:00","NVDA(US67066G1040) Split 10 for 1 (NVDA, NVIDIA CORP, US67066G1040)",90,0,0,0,
            Corporate Actions,Data,Stocks,USD,2024-06-12,"2024-06-11, 20:25:00","GE(US3696043013) Spinoff  1 for 4 (GEV, GE VERNOVA INC, US36828A1016)",3,0,500,0,
            """)
        #expect(statement.entries.map(\.kind) == [.split, .transferIn])
        #expect(statement.entries.map(\.instrument?.symbol) == ["NVDA", "GEV"])
        #expect(statement.entries[1].amount == 0)
    }

    @Test func flexQuery() throws {
        let trades = try parse("""
            "Symbol","ISIN","AssetClass","CurrencyPrimary","DateTime","Quantity","TradePrice","TradeMoney","IBCommission","IBCommissionCurrency","Buy/Sell","TradeID"
            "VWCE","IE00BK5BQT80","STK","EUR","20250203;103000","10","120.5","1205","-1.25","EUR","BUY","77"
            "VWCE","IE00BK5BQT80","STK","EUR","20250204;103000","-4","121","-484","-1.25","EUR","SELL","78"
            """)
        #expect(trades.holdings == ["VWCE": 6])
        #expect(trades.entries[0].date == at(2025, 2, 3, 10, 30))
        #expect(trades.entries[1].amount == 484)
        #expect(trades.entries[1].externalID == "78")
    }

    @Test func transactionHistory() throws {
        let statement = try parse("""
            Statement,Header,Field Name,Field Value
            Statement,Data,Title,Transaction History
            Statement,Data,Period,"January 1, 2025 - December 31, 2025"
            Summary,Header,Field Name,Field Value
            Summary,Data,Base Currency,EUR
            Summary,Data,Starting Cash,0.0
            Summary,Data,Ending Cash,123.45
            Transaction History,Header,Date,Account,Description,Transaction Type,Symbol,Quantity,Price,Price Currency,Gross Amount ,Commission,Net Amount
            Transaction History,Data,2025-12-01,U***1,BRK B(US0846707026) Cash Dividend USD 1.00 per Share,Dividend,BRK B,-,-,-,9.0,-,9.0
            Transaction History,Data,2025-12-01,U***1,BRK B(US0846707026) Cash Dividend - US Tax,Foreign Tax Withholding,BRK B,-,-,-,-1.35,-,-1.35
            Transaction History,Data,2025-11-01,U***1,FX Translations P&L,Adjustment,-,-,-,-,-0.4,-,-0.4
            Transaction History,Data,2025-10-01,U***1,Net Amount in Base from Forex Trade: 0.8 EUR.USD,Forex Trade Component,EUR.USD,0.8,1.17,USD,2.5E-4,-,2.5E-4
            Transaction History,Data,2025-09-01,U***1,EUR Debit Interest for Aug-2025,Debit Interest,-,-,-,-,-0.7,-,-0.7
            Transaction History,Data,2025-08-01,U***1,BERKSHIRE HATHAWAY INC-CL B,Sell,BRK B,-1.0,500.0,USD,430.0,-0.9,429.1
            Transaction History,Data,2025-07-01,U***1,BERKSHIRE HATHAWAY INC-CL B,Buy,BRK B,10.0,480.0,USD,-4100.0,-1.0,-4101.0
            Transaction History,Data,2025-06-01,U***1,Snapshot Fee,Other Fee,-,-,-,-,-0.01,-,-0.01
            Transaction History,Data,2025-06-01,U***1,Something new,Novelty,-,-,-,-,1.0,-,1.0
            Transaction History,Data,2025-05-01,U***1,Electronic Fund Transfer,Deposit,-,-,-,-,5000.0,-,5000.0
            """)
        #expect(statement.source == .interactiveBrokers)
        #expect(statement.currency == "EUR")
        #expect(statement.kinds == [.deposit, .fee, .buy, .sell, .interest, .deposit, .withdrawal, .dividend, .tax])
        #expect(statement.holdings == ["BRK B": 9])
        let purchase = try statement.first(.buy)
        #expect(purchase.instrument?.isin == "US0846707026")
        #expect(purchase.instrument?.currency == "USD")
        #expect(purchase.price == 480)
        #expect(purchase.amount == 4100)
        #expect(purchase.fee == 1)
        #expect(statement.balances.map(\.amount) == [d("123.45")])
        #expect(statement.skipped.map(\.reason) == ["Type not known"])
    }

    @Test func statementWithTradesAlone() throws {
        let statement = try parse("""
            Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Exchange,Quantity,T. Price,Proceeds,Comm/Fee,Basis,Realized P/L,Code
            Trades,Data,Order,Stocks,USD,MSFT,"2025-02-03, 10:30:00",-,10,400,-4000,-1,4001,0,O
            Trades,Data,Trade,Stocks,USD,MSFT,"2025-02-03, 10:30:00",IBKRATS,10,400,-4000,-1,4001,0,O
            Trades,Data,ClosedLot,Stocks,USD,MSFT,2024-02-03,,10,400,,,4001,0,LT
            """)
        #expect(statement.source == .interactiveBrokers)
        #expect(statement.holdings == ["MSFT": 10])
    }

    @Test func otherLanguagesAndPDFGetAdvice() {
        #expect(throws: ImportError.self) { try parsePDF("Interactive Brokers Ireland Limited\nActivity Statement\nJanuary 2025") }
        #expect(throws: ImportError.self) {
            try parse("""
                Statement,Header,Field Name,Field Value
                Statement,Data,Title,Umsatzübersicht
                Transaktionen,Header,DataDiscriminator,Vermögenswertkategorie,Währung,Symbol,Datum/Zeit,Menge
                Transaktionen,Data,Order,Aktien,USD,MSFT,"2025-02-03, 10:30:00",10
                """)
        }
    }
}

@Suite struct DegiroTests {
    @Test func transactionsCSV() throws {
        let statement = try parse("""
            Datum,Čas,Produkt,ISIN,Referenční burza,Místo provedení,Počet,Cena,,Hodnota v domácí měně,,Hodnota,,Směnný kurz,Transaction and/or third,,Celkem,,ID objednávky
            14-03-2025,16:05,APPLE INC,US0378331005,NDQ,XNAS,-2,"250,0000",USD,"500,00",USD,"460,00",EUR,"1,0870","-2,00",EUR,"458,00",EUR,bbb
            12-03-2025,10:32,ISHARES CORE MSCI WORLD,IE00B4L5Y983,XET,XETA,10,"101,2500",EUR,"-1012,50",EUR,"-1012,50",EUR,,"-3,00",EUR,"-1015,50",EUR,aaa
            12-03-2025,10:32,RIO TINTO,GB0007188757,LSE,XLON,5,"4800,0000",GBX,"-24000,00",GBX,"-285,00",EUR,"84,21","-4,90",EUR,"-289,90",EUR,ccc
            """)
        #expect(statement.source == .degiro)
        #expect(statement.kinds == [.buy, .buy, .sell])
        #expect(statement.holdings == ["IE00B4L5Y983": 10, "GB0007188757": 5, "US0378331005": -2])
        let fund = statement.entries[0]
        #expect(fund.price == d("101.25"))
        #expect(fund.amount == d("1012.5"))
        #expect(fund.fee == 3)
        #expect(fund.instrument?.exchangeSuffix == ".DE")
        #expect(fund.instrument?.name == "iShares Core MSCI World")
        #expect(statement.entries[1].price == 48)
        #expect(statement.entries[1].priceCurrency == "GBP")
        #expect(statement.entries[1].amount == 285)
    }

    @Test func newerTransactionsCSV() throws {
        let statement = try parse("""
            Date,Time,Product,ISIN,Reference exchange,Venue,Quantity,Price,,Local value,,Value EUR,Exchange rate,AutoFX Fee,Transaction and/or third party fees EUR,Total EUR,Order ID,
            14-01-2026,16:05,APPLE INC,US0378331005,NDQ,XNAS,2,"250,0000",USD,"-500,00",USD,"-430,00","1,1628","-1,07","-2,00","-433,07",,abc
            """)
        let entry = try statement.first(.buy)
        #expect(entry.amount == 430)
        #expect(entry.fee == d("3.07"))
        #expect(entry.currency == "EUR")
    }

    @Test func transactionsPDFInBothLayouts() throws {
        let statement = try parsePDF("""
            DEGIRO Bank
            12-01-2026 10:32 ISHARES CORE MSCI WORLD IE00B4L5Y983 XET XETA 1.500 110,2500 EUR -165.375,00 EUR -165.375,00 0,00 -3,00 -165.378,00
            08-08-2022 16:42 COCA-COLA CO US1912161007 NSY CDED 16 64,82 USD -1.037,12 USD -1.016,00 EUR 1,0208 -0,50 EUR -1.016,50 EUR
            29-03-2019 12:18 BASF DE000BASF111 XET -3 EUR 65,00 EUR 195,00 EUR 195,00 EUR -2,04 EUR 192,96
            29-03-2019 12:18 ODX5 C11500.00 29MAR19 DE000C21EMZ1 ERX -3 EUR 30,00 EUR 450,00 EUR 450,00 EUR -2,70 EUR 447,30
            """)
        #expect(statement.entries.map(\.quantity) == [3, 16, 1500])
        #expect(statement.entries.map(\.amount) == [195, 1016, 165_375])
        #expect(statement.entries.map(\.fee) == [d("2.04"), d("0.5"), 3])
        #expect(statement.entries.map(\.priceCurrency) == ["EUR", "USD", "EUR"])
        #expect(statement.skipped.count == 1)
    }

    @Test func transactionsPDFWithSpacesBetweenThousands() throws {
        let statement = try parsePDF("""
            DEGIRO Bank
            d'exécution locale CHF change conversion
            12-03-2025 10:32 HERMES INTERNATIONAL FR0000052292 EPA XPAR 2 612,5000 EUR -1 225,00 EUR -1 150,20 1,0650 -2,88 -4,60 -1 157,68
            13-03-2025 10:32 ISHARES CORE MSCI IE00B4L5Y983 XET XETA 1 250 101,2000 EUR -126 500,00 EUR -118 779,34 1,0650 -296,95 -3,00 -119 079,29
            WORLD UCITS ETF
            14-03-2025 15:37 COCA-COLA CO US1912161007 NYS 2048 5,00 USD 10 240,00 USD 9 012,40 CHF 1,1362 -0,71 CHF 9 011,69 CHF
            14-03-2025 15:38 COCA-COLA CO US1912161007 NYS 1 0,00 USD 0,00 USD 0,00 CHF 1,1362 0,00 CHF
            17-03-2025 11:02 MTS C20.00 19MAR25 ES0A01980291 MEF XMRV 2 0,90 EUR -180,00 EUR -180,00 EUR -3,00 EUR -183,00 EUR
            """)
        #expect(statement.entries.map(\.quantity) == [2, 1250, 2048, 1])
        #expect(statement.entries.map(\.price) == [d("612.5"), d("101.2"), 5, 0])
        #expect(statement.entries.map(\.amount) == [d("1150.2"), d("118779.34"), d("9012.4"), 0])
        #expect(statement.entries.map(\.fee) == [d("7.48"), d("299.95"), d("0.71"), 0])
        #expect(Set(statement.entries.map(\.currency)) == ["CHF"])
        #expect(statement.entries[1].instrument?.name == "iShares Core MSCI World UCITS ETF")
        #expect(statement.entries[1].instrument?.assetClass == .etf)
        #expect(statement.skipped.map(\.reason) == ["Options and futures are not supported"])
    }

    /// A split is a sale and a purchase at the same moment for the same money, which is not a gain.
    @Test func splitsAreNotTrades() throws {
        let statement = try parsePDF("""
            DEGIRO Bank
            01-06-2020 09:00 APPLE INC US0378331005 NDQ XNAS 4 300,00 USD -1.200,00 USD -1.080,00 EUR 1,1111 -0,50 EUR -1.080,50 EUR
            31-08-2020 00:00 APPLE INC US0378331005 NDQ XNAS -4 499,20 USD 1.996,80 USD 1.682,31 EUR 1,1869 0,00 EUR 1.682,31 EUR
            31-08-2020 00:00 APPLE INC US0378331005 NDQ XNAS 16 124,80 USD -1.996,80 USD -1.682,31 EUR 1,1869 0,00 EUR -1.682,31 EUR
            """)
        #expect(statement.kinds == [.buy, .split])
        #expect(statement.holdings == ["US0378331005": 16])
    }

    @Test func transactionsPDFWithSwissNumbers() throws {
        let statement = try parsePDF("""
            DEGIRO Bank
            26-08-2025 17:55 NESTLE SA CH0038863350 SWX XSWX 1'200 98.5000 CHF -118'200.00 CHF -118'200.00 CHF -5.00 CHF -118'205.00 CHF
            27-08-2025 17:55 APPLE INC US0378331005 NDQ -5 100 USD 500.00 USD 410.25 CHF 1.2188 -0.96 CHF 409.29 CHF
            """)
        #expect(statement.entries.map(\.quantity) == [1200, 5])
        #expect(statement.entries.map(\.price) == [d("98.5"), 100])
        #expect(statement.entries.map(\.amount) == [118_200, d("410.25")])
        #expect(statement.entries.map(\.fee) == [5, d("0.96")])
    }

    @Test func accountCSV() throws {
        let statement = try parse("""
            Datum,Tijd,Valutadatum,Product,ISIN,Omschrijving,FX,Mutatie,,Saldo,,Order Id
            05-03-2025,07:00,04-03-2025,COCA-COLA CO,US1912161007,Dividend,,USD,"9,70",USD,"8,24",
            05-03-2025,07:00,04-03-2025,COCA-COLA CO,US1912161007,Dividendbelasting,,USD,"-1,46",USD,"-1,46",
            03-03-2025,10:00,28-02-2025,,,DEGIRO Aansluitingskosten 2025 (Xetra - XET),,EUR,"-2,50",EUR,"97,50",
            02-03-2025,10:00,02-03-2025,,,iDEAL storting,,EUR,"100,00",EUR,"100,00",
            """)
        #expect(statement.source == .degiroAccount)
        #expect(statement.kinds == [.fee, .tax, .dividend] || statement.kinds == [.fee, .dividend, .tax])
        #expect(statement.balances.last { $0.currency == "USD" }?.amount == d("8.24"))
        #expect(statement.balances.last { $0.currency == "EUR" }?.amount == d("97.5"))
        #expect(try statement.first(.tax).amount == d("1.46"))
    }

    @Test func accountPDF() throws {
        let statement = try parsePDF("""
            flatexDEGIRO Bank Dutch Branch, trading under the name DEGIRO
            Date Time Value date Product ISIN Description FX Change Balance
            12-03-2025 08:05 11-03-2025 COCA-COLA CO US1912161007 Dividend USD 46.00 USD 39.10
            12-03-2025 08:05 11-03-2025 COCA-COLA CO US1912161007 Dividend Tax USD -6.90 USD -6.90
            04-01-2025 05:36 03-01-2025 Transfer from your Cash Account at flatex Bank: 7.5 EUR EUR 210.47
            """)
        #expect(statement.source == .degiroAccount)
        #expect(statement.entries.count == 2)
        #expect(statement.balances.contains { $0.currency == "EUR" && $0.amount == d("210.47") })
        #expect(statement.balances.contains { $0.currency == "USD" && $0.amount == d("39.10") })
    }

    @Test func accountPDFWithoutValueDates() throws {
        let statement = try parsePDF("""
            DEGIRO B.V.
            Datum Uhrzeit Produkt ISIN Beschreibung FX Änderung Saldo
            08-06-2017 11:58 COCA-COLA CO US1912161007 Transaktionsgebühr EUR -2,00 EUR 3 835,49
            08-06-2017 11:58 COCA-COLA CO US1912161007 Kauf 10 zu je 41,5 USD -415,00 USD -415,00
            07-06-2017 07:04 COCA-COLA CO US1912161007 ADR/GDR Weitergabegebühr USD -0,04 USD 1 204,96
            06-06-2017 07:04 COCA-COLA CO US1912161007 Dividendensteuer USD -180,75 USD 1 205,00
            06-06-2017 07:04 COCA-COLA CO US1912161007 Dividende USD 1 205,00 USD 1 385,75
            05-06-2017 07:04 TELEFONICA ES0178430E18 Spanish Transaction Tax EUR -1,20 EUR 3 837,49
            02-06-2017 00:00 Einrichtung von EUR -2,50 EUR 3 838,69
            Handelsmodalitäten
            01-06-2017 00:00 Flatex Interest EUR -0,25 EUR 3 841,19
            """)
        #expect(statement.kinds == [.interest, .fee, .tax, .tax, .dividend, .fee])
        #expect(statement.entries.map(\.amount) == [d("-0.25"), d("2.5"), d("1.2"), d("180.75"), 1205, d("0.04")])
        #expect(statement.balances.last { $0.currency == "EUR" }?.amount == d("3835.49"))
    }

    @Test func accountCSVWithoutValueDates() throws {
        let statement = try parse("""
            Datum,Tijd,Product,ISIN,Omschrijving,FX,Mutatie,,Saldo,,Order Id
            05-03-2018,07:00,COCA-COLA CO,US1912161007,Dividend,,USD,"9,70",USD,"8,24",
            """)
        #expect(statement.source == .degiroAccount)
        #expect(try statement.first(.dividend).amount == d("9.7"))
        #expect(statement.balances.map(\.amount) == [d("8.24")])
    }
}

@Suite struct ExchangeTests {
    @Test func binanceTrades() throws {
        let statement = try parse("""
            Date(UTC),Pair,Side,Price,Executed,Amount,Fee
            2025-01-05 10:00:00,BTCUSDT,BUY,95000,0.01BTC,950USDT,0.00001BTC
            2025-01-06 10:00:00,ETHBTC,BUY,0.035,1ETH,0.005BTC,0.001BNB
            2025-01-07 10:00:00,BTCEUR,SELL,92000,0.002BTC,184EUR,0.184EUR
            """)
        #expect(statement.source == .binance)
        #expect(statement.holdings == ["BTC": d("0.00299"), "ETH": 1, "BNB": d("-0.001")])
        let first = statement.entries[0]
        #expect(first.currency == "USDT")
        #expect(first.quantity == d("0.00999"))
        let swap = statement.entries.filter { $0.currency == "BTC" }
        #expect(swap.map(\.kind).sorted { $0.rawValue < $1.rawValue } == [.buy, .sell])
        #expect(statement.entries.last?.fee == d("0.184"))
    }

    @Test func binanceHistoryJoinsTheRowsOfOneTrade() throws {
        let statement = try parse("""
            User_ID,UTC_Time,Account,Operation,Coin,Change,Remark
            1,2025-01-01 09:00:00,Spot,Deposit,EUR,1000,
            1,2025-01-02 10:00:00,Spot,Transaction Spend,EUR,-300,
            1,2025-01-02 10:00:00,Spot,Transaction Buy,BTC,0.002,
            1,2025-01-02 10:00:00,Spot,Transaction Buy,BTC,0.001,
            1,2025-01-02 10:00:00,Spot,Transaction Fee,BTC,-0.000003,
            1,2025-01-03 10:00:00,Spot,Binance Convert,BTC,-0.001,
            1,2025-01-03 10:00:00,Spot,Binance Convert,SOL,0.5,
            1,2025-01-04 00:00:00,Earn,Simple Earn Flexible Interest,SOL,0.0001,
            1,2025-01-04 01:00:00,Spot,Simple Earn Flexible Subscription,SOL,-0.5,
            1,2025-01-04 01:00:00,Earn,Simple Earn Flexible Subscription,SOL,0.5,
            1,2025-01-05 01:00:00,Spot,Withdraw,SOL,-0.1,
            """)
        #expect(statement.holdings == ["BTC": d("0.001997"), "SOL": d("0.4001")])
        #expect(statement.cash("EUR") == 700)
        #expect(statement.skipped.isEmpty)
    }

    @Test func binanceHistoryWithRarerRows() throws {
        let statement = try parse("""
            User_ID,UTC_Time,Account,Operation,Coin,Change,Remark
            1,2025-01-01 09:00:00,Spot,Buy Crypto With Fiat,ETH,2,
            1,2025-01-02 09:00:00,Spot,ETH 2.0 Staking,ETH,-1,
            1,2025-01-02 09:00:00,Spot,ETH 2.0 Staking,BETH,1,
            1,2025-01-03 09:00:00,Spot,ETH 2.0 Staking Rewards,BETH,0.001,
            1,2025-01-04 09:00:00,Spot,Transaction Sold,ETH,-0.5,
            1,2025-01-04 09:00:01,Spot,Transaction Revenue,USDT,1500,
            1,2025-01-04 09:00:01,Spot,Transaction Fee,BNB,-0.001,
            1,2025-01-04 09:00:01,Spot,Transaction Fee,USDT,-1.5,
            1,2025-01-05 09:00:00,Spot,Transfer Between Spot Account and UM Futures Account,USDT,-100,
            1,2025-01-05 09:00:00,USD-MFutures,Transfer Between Spot Account and UM Futures Account,USDT,100,
            1,2025-01-05 10:00:00,USD-MFutures,Funding Fee,USDT,-0.2,
            1,2025-01-06 09:00:00,Spot,transfer_out,USDT,-50,
            1,2025-01-07 09:00:00,Spot,Token Swap - Distribution,NEWC,5,
            1,2025-01-08 09:00:00,Spot,Flexible Loan - Borrow,USDT,200,
            """)
        #expect(statement.holdings == ["ETH": d("0.5"), "BETH": d("1.001"), "BNB": d("-0.001"), "NEWC": 5])
        #expect(statement.kinds == [.transferIn, .sell, .buy, .reward, .sell, .fee, .transferIn])
        let sale = statement.entries[4]
        #expect(sale.amount == 1500)
        #expect(sale.fee == d("1.5"))
        #expect(statement.cash("USDT") == d("1498.5"))
        #expect(statement.skipped.map(\.reason) == ["Margin and futures are not supported", "Loans are not supported"])
    }

    @Test func binanceConversions() throws {
        let statement = try parse("""
            Date,Wallet,Pair,Type,Sell,Buy,Price,Inverse Price,Date Updated,Status
            2025-01-05 10:00:00,Spot Wallet,USDTBTC,Market,100 USDT,0.001 BTC,1 USDT = 0.00001 BTC,1 BTC = 100000 USDT,2025-01-05 10:00:01,Successful
            """)
        #expect(statement.holdings == ["BTC": d("0.001")])
    }

    @Test func coinbase() throws {
        let statement = try parse("""
            Transactions
            User,Someone,abc
            ID,Timestamp,Transaction Type,Asset,Quantity Transacted,Price Currency,Price at Transaction,Subtotal,Total (inclusive of fees and/or spread),Fees and/or Spread,Notes
            1,2025-01-05 10:00:00 UTC,Buy,BTC,0.01,EUR,€90000,€900.00,€913.41,€13.41,Bought 0.01 BTC for 913.41 EUR
            2,2025-01-06 10:00:00 UTC,Convert,BTC,-0.004,EUR,€90000,€360.00,€363.00,€3.00,Converted 0.004 BTC to 0.11 ETH
            3,2025-01-07 10:00:00 UTC,Staking Income,ETH,0.001,EUR,€3000,€3.00,€3.00,€0.00,
            4,2025-01-08 10:00:00 UTC,Send,ETH,-0.05,EUR,€3000,€150.00,€150.00,€0.00,Sent 0.05 ETH
            5,2025-01-09 10:00:00 UTC,Deposit,EUR,100,EUR,€1,€100.00,€100.00,€0.00,
            """)
        #expect(statement.source == .coinbase)
        #expect(statement.holdings == ["BTC": d("0.006"), "ETH": d("0.061")])
        let purchase = statement.entries[0]
        #expect(purchase.amount == 900)
        #expect(purchase.fee == d("13.41"))
        // The coins received are worth what was given up, less the fee.
        #expect(statement.entries.first { $0.kind == .buy && $0.instrument?.symbol == "ETH" }?.amount == 357)
    }

    @Test func krakenLedger() throws {
        let statement = try parse("""
            "txid","refid","time","type","subtype","aclass","asset","wallet","amount","fee","balance"
            "","R0","2025-01-01 08:00:00","deposit","","currency","ZEUR","spot / main",500.0000,0,""
            "L1","R1","2025-01-01 09:00:00","deposit","","currency","ZEUR","spot / main",500.0000,0,500.0000
            "L2","R2","2025-01-02 09:00:00","trade","tradespot","currency","ZEUR","spot / main",-300.0000,0.7800,199.2200
            "L3","R2","2025-01-02 09:00:00","trade","tradespot","currency","XXBT","spot / main",0.0033000000,0,0.0033000000
            "L4","R3","2025-01-03 09:00:00","staking","","currency","DOT28.S","spot / main",0.5000,0,0.5000
            "L5","R4","2025-01-04 09:00:00","earn","reward","currency","ETH2.S","earn / bonded",0.0100,0.0010,0.0090
            "L6","R5","2025-01-05 09:00:00","earn","autoallocation","currency","XXBT","spot / main",-0.0010,0,0.0023
            "L7","R6","2025-01-06 09:00:00","withdrawal","","currency","XXBT","spot / main",-0.0010,0.0001,0.0012
            "L8","R7","2025-01-07 09:00:00","earn","","currency","XXBT","earn / flexible",0.0010,0,0.0010
            "L9","R8","2025-01-08 09:00:00","transfer","delistingconversion","currency","NEWC","spot / main",3,0,3
            """)
        #expect(statement.source == .kraken)
        #expect(statement.holdings == ["BTC": d("0.0022"), "DOT": d("0.5"), "ETH": d("0.009"), "NEWC": 3])
        #expect(statement.cash("EUR") == d("199.22"))
        #expect(statement.skipped.isEmpty)
    }

    @Test func krakenTrades() throws {
        let statement = try parse("""
            "txid","ordertxid","pair","time","type","ordertype","price","cost","fee","vol","margin","misc","ledgers"
            "T1","O1","XXBTZEUR","2025-01-02 09:00:00","buy","limit",90000,270,0.70,0.003,0,"",""
            "T2","O2","SOL/USD","2025-01-03 09:00:00","sell","market",200,400,1.04,2,0,"",""
            """)
        #expect(statement.holdings == ["BTC": d("0.003"), "SOL": -2])
        #expect(statement.entries.map(\.currency) == ["EUR", "USD"])
        #expect(statement.entries.map(\.fee) == [d("0.7"), d("1.04")])
    }

    @Test(arguments: [
        ("XXBT", "BTC"), ("XBT.M", "BTC"), ("XETH", "ETH"), ("ETH2.S", "ETH"), ("ZEUR", "EUR"), ("EUR.HOLD", "EUR"), ("XDG", "DOGE"),
        ("DOT28.S", "DOT"), ("ATOM21.S", "ATOM"), ("SOL.F", "SOL"), ("USDC", "USDC"), ("XTZ.S", "XTZ"), ("ZETA", "ZETA"), ("1INCH", "1INCH"),
    ])
    func krakenCoinNames(raw: String, expected: String) {
        #expect(KrakenParser.coin(raw) == expected)
    }
}

@Suite struct UnknownFileTests {
    @Test func unknownLayoutsAreReported() {
        #expect(throws: ImportError.notRecognized) { try parse("Foo,Bar\n1,2") }
    }

    @Test func titlesInOtherLanguagesAreGuessed() throws {
        let file = try document("""
            Datum;Typ av transaktion;Värdepapper/beskrivning;Antal;Kurs;Belopp;Transaktionsvaluta;Courtage (SEK);ISIN
            2025-01-14;Köp;Example Fond;10,5;154,66;-1623,93;SEK;1,5;SE0000000009
            2025-01-20;Sälj;Example Fond;-2,5;160;400;SEK;1;SE0000000009
            """)
        let mapping = ColumnMapping.guess(for: file.sheets[0])
        #expect(mapping.problem == nil)
        #expect(mapping.decimalMark == .comma)
        let statement = mapping.read(file.sheets[0], assumedCurrency: nil)
        #expect(statement.kinds == [.buy, .sell])
        #expect(statement.holdings.values.first == 8)
        #expect(statement.entries[0].amount == d("1623.93"))
        #expect(statement.entries[0].currency == "SEK")
    }

    @Test func aFileWithoutATypeColumnUsesTheSign() throws {
        let file = try document("""
            Trade Date,Symbol,Quantity,Price per share in USD,Fee
            01/25/2025,VTI,3,$290.10,$1
            01/02/2025,VTI,-1,$288,$1
            """)
        let mapping = ColumnMapping.guess(for: file.sheets[0])
        #expect(mapping.dayOrder == .monthFirst)
        let statement = mapping.read(file.sheets[0], assumedCurrency: "USD")
        #expect(statement.kinds == [.sell, .buy])
        #expect(statement.entries[1].amount == d("870.3"))
        #expect(Day(statement.entries[0].date) == Day(year: 2025, month: 1, day: 2))
    }

    @Test func aBankFileGivesBalances() throws {
        let file = try document("""
            Booking date;Description;Amount;Currency;Balance
            03.02.2025;Rent;-500,00;EUR;1.500,00
            01.02.2025;Salary;2.000,00;EUR;2.000,00
            """)
        let mapping = ColumnMapping.guess(for: file.sheets[0])
        #expect(mapping.problem == nil)
        let statement = mapping.read(file.sheets[0], assumedCurrency: nil)
        #expect(statement.accountKind == .bank)
        #expect(statement.balances.map(\.amount) == [2000, 1500])
    }

    @Test func mappingsSurviveSaving() throws {
        let mapping = ColumnMapping(headerRow: 2, columns: [.date: 0, .symbol: 3, .quantity: 4, .price: 5], decimalMark: .comma)
        let data = try JSONEncoder().encode(SavedMapping(signature: "a|b", mapping: mapping))
        #expect(try JSONDecoder().decode(SavedMapping.self, from: data).mapping == mapping)
        #expect(String(decoding: data, as: UTF8.self).contains("\"quantity\":4"))
    }
}
