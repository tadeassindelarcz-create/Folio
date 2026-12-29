#if DEBUG
import FolioCore
import Foundation

/// Lets the interface tests start with known contents, away from the user's data and without a network.
enum TestLaunch {
    @MainActor static func state() -> AppState? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("--testing") else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "FolioTest-\(UUID())")
        let defaults = UserDefaults(suiteName: "FolioTest-\(UUID())") ?? .standard
        defaults.set("EUR", forKey: "baseCurrency")
        let workspace = Workspace(
            store: LibraryStore(folder: folder), cache: MarketCache(file: folder.appending(path: "Market.json")),
            client: MarketClient(transport: NoNetwork()), defaults: defaults)
        let state = AppState(workspace: workspace)
        state.hidesAmounts = false
        workspace.open()
        if arguments.contains("--sample") { workspace.showSample() }
        if let index = arguments.firstIndex(of: "--import"), arguments.indices.contains(index + 1) {
            let file = URL(fileURLWithPath: arguments[index + 1])
            Task { state.importFiles([file]) }
        }
        return state
    }

    private struct NoNetwork: MarketTransport {
        func get(_ url: URL) async throws -> Data { throw MarketError.offline }
        func open(_ url: URL) -> any MarketSocket { Closed() }

        private struct Closed: MarketSocket {
            func send(_ text: String) async throws { throw MarketError.offline }
            func receive() async throws -> String { throw MarketError.offline }
            func close() {}
        }
    }
}
#endif
