import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The network as the market code sees it, so that tests can stand in for it.
public protocol MarketTransport: Sendable {
    func get(_ url: URL) async throws -> Data
    func open(_ url: URL) -> any MarketSocket
}

public protocol MarketSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> String
    func close()
}

public struct NetworkTransport: MarketTransport {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        // Yahoo turns away programs that do not look like a browser at all.
        configuration.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Folio/1.0"]
        session = URLSession(configuration: configuration)
    }

    public func get(_ url: URL) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: URLRequest(url: url))
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw MarketError.offline
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 404: throw MarketError.unknownSymbol
        case 429, 503, 999: throw MarketError.busy
        default: throw MarketError.badResponse
        }
    }

    public func open(_ url: URL) -> any MarketSocket {
        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = 4 << 20
        task.resume()
        return NetworkSocket(task: task)
    }

    private struct NetworkSocket: MarketSocket {
        let task: URLSessionWebSocketTask

        func send(_ text: String) async throws { try await task.send(.string(text)) }

        func receive() async throws -> String {
            switch try await task.receive() {
            case .string(let text): return text
            case .data(let data): return String(decoding: data, as: UTF8.self)
            @unknown default: return ""
            }
        }

        func close() { task.cancel(with: .goingAway, reason: nil) }
    }
}
