import Foundation

/// Reads Kraken's public price stream, the source for the coins it trades.
enum KrakenFeed {
    enum Message: Equatable {
        case quote(symbol: String, Quote)
        /// Kraken does not trade this pair.
        case rejected(symbol: String)
        case other
    }

    /// Nil for coins whose ticker stands for another coin on Kraken, or may do so.
    static func pair(for quoteSymbol: String) -> String? {
        guard let coin = CryptoDirectory.coin(quotedAs: quoteSymbol), !["LUNA", "ONE"].contains(coin.symbol) else { return nil }
        return coin.symbol + "/USD"
    }

    static func subscription(_ pairs: [String], subscribe: Bool = true) -> String {
        let message: [String: Any] = [
            "method": subscribe ? "subscribe" : "unsubscribe",
            "params": ["channel": "ticker", "symbol": pairs.sorted(), "event_trigger": "trades"] as [String: Any],
        ]
        let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func messages(from text: String, now: Date = Date()) -> [Message] {
        struct Envelope: Decodable {
            struct Ticker: Decodable {
                var symbol: String
                var last: Double
                var change: Double?
                var bid: Double?
                var ask: Double?

                /// The last trade of a rarely traded coin can be old, while the offers are current.
                var price: Double {
                    guard let bid, let ask, bid > 0, ask >= bid else { return last }
                    return min(max(last, bid), ask)
                }
            }
            var channel: String?
            var method: String?
            var success: Bool?
            var symbol: String?
            var data: [Ticker]?

            enum CodingKeys: String, CodingKey { case channel, method, success, symbol, data }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                channel = try container.decodeIfPresent(String.self, forKey: .channel)
                method = try container.decodeIfPresent(String.self, forKey: .method)
                success = try container.decodeIfPresent(Bool.self, forKey: .success)
                symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
                // Other channels put other things in "data".
                data = channel == "ticker" ? try container.decodeIfPresent([Ticker].self, forKey: .data) : nil
            }
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: Data(text.utf8)) else { return [.other] }
        if envelope.method == "subscribe", envelope.success == false, let symbol = envelope.symbol { return [.rejected(symbol: symbol)] }
        return (envelope.data ?? []).filter { $0.last > 0 }.map { ticker in
            // "change" covers the last 24 hours, in dollars.
            .quote(
                symbol: ticker.symbol,
                Quote(
                    price: ticker.price, currency: "USD", previousClose: ticker.change.map { ticker.last - $0 }, time: now, session: .regular))
        }
    }
}
