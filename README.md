# Folio

**See what your shares, funds, crypto and savings are worth together, as prices move.**
A free Mac app. Your data stays on your Mac.

[**Download Folio**](https://github.com/tadeassindelarcz-create/Folio/releases/latest/download/Folio.dmg) for macOS 14 or newer (Apple silicon and Intel) · [How to install](#install)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/overview-dark.png">
  <img src="docs/overview-light.png" width="800" alt="The overview: net worth, its chart over the last year, and the accounts. The data is made up.">
</picture>

## What it does

- **Net worth at a glance.** Investments, bank accounts and savings in one total, in your main currency, with a chart of how it got there.
- **Prices that update by themselves.** Shares, ETFs, funds and major crypto.
- **Statement import.** Drop in a file from your app. Folio shows what it found before it adds anything, and skips what it already has.
- **Entry by hand.** Search for an investment and type in what you bought. Funds that no price service covers can have prices you enter yourself.
- **Honest gains.** Unrealised and realised gains, dividends, interest, fees, taxes, share splits and the exchange rate of each day all count.
- **Nothing is final.** Every change can be undone, every import can be taken back, and there is a daily backup.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/holding-dark.png">
  <img src="docs/holding-light.png" width="800" alt="One investment: its price chart with every purchase, the average price paid and the gain.">
</picture>

## Install

1. Download [Folio.dmg](https://github.com/tadeassindelarcz-create/Folio/releases/latest/download/Folio.dmg), open it and drag Folio to Applications.
2. Open Folio. macOS says that it could not verify the app, because it is not signed with a paid Apple developer account. Click **Done**.
3. Open **System Settings › Privacy & Security**, scroll down to the message about Folio, click **Open Anyway** and confirm with your password.

You only need to do this once for each version. If you would rather not trust a download, you can [build it yourself](#build-it-yourself).

## Import statements

Choose **File › Import Statements…** or drop files on the window. Take a statement that covers your whole history, or import several one after another. Menus in these apps move now and then, so look around if a step has a new name.

| App | What to export | Where to find it |
| --- | --- | --- |
| Revolut stocks | Account statement, Excel or PDF | Invest › More › Documents › Stocks › Account statement |
| Revolut crypto | Account statement, Excel or PDF | Crypto › More › Documents › Account statement |
| Revolut accounts | Statement, Excel | The account › Statement. Folio reads the balance, not your payments |
| Trading 212 | History, CSV | Menu › History › Export. One year at a time, with everything ticked |
| XTB | Cash operations, Excel or CSV | Account history › Cash operations › Export |
| Interactive Brokers | Activity statement or Transaction history, CSV, in English | Performance & Reports › Statements › Activity, or Performance & Reports › Transaction History |
| Degiro | Transactions and Account statement, CSV or Excel | On the website: Inbox › Transactions › Export, and the same for Account statement |
| Binance | Transaction history, CSV | On the website: Wallet › Asset History › Export Transaction Records |
| Coinbase | Transaction history, CSV | On the website: your profile › Taxes › Transaction history |
| Kraken | Ledgers, CSV | On the website: History › Export › Ledgers |

**Another app?** Any CSV, Excel or PDF file with a table works. Folio asks once what each column means and remembers it for the next file.

## Prices

| | Source | How fresh |
| --- | --- | --- |
| Crypto | Kraken, Yahoo Finance | Live, day and night |
| US shares and ETFs | Yahoo Finance | Live while the market is open |
| European shares and ETFs | Yahoo Finance | Often about 15 minutes behind |
| Funds | Yahoo Finance | One price a day |
| Exchange rates | European Central Bank, Yahoo Finance | The rate of each past day, and today's rate live |

These services are free and make no promises, so check a price with your broker before you trade on it. Folio is for keeping an overview. It gives no financial or tax advice.

## Privacy

Folio has no account, no server and no tracking. What you enter and import is stored in one file on your Mac: `~/Library/Application Support/Folio/Library.json`. To get prices, Folio sends the price services the codes and names of what you hold or search for, such as `AAPL`. How much you have, who you are and your statements never leave your Mac.

## Build it yourself

You need Xcode 26. Open `Folio.xcodeproj` and press Run.

- `App` is the interface, written in SwiftUI.
- `Packages/FolioCore` is everything else: reading statements, prices, totals and storage. It has no outside dependencies. Run its tests with `swift test --package-path Packages/FolioCore`.
- `UITests` walks through the app with made-up data.
- `scripts/make-dmg.sh` builds the download.

## License

[MIT](LICENSE). You may use, change and share the code, as long as you keep the license text with it.
