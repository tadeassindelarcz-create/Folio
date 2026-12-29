#if DEBUG
import FolioCore
import Foundation

/// Lets the interface tests start with known contents, away from the user's data and without a network.
enum TestLaunch {
    @MainActor static func state() -> AppState? {
        let environment = ProcessInfo.processInfo.environment
        guard let contents = environment["FOLIO_TEST"] else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "FolioTest-\(UUID())")
        let defaults = UserDefaults(suiteName: "FolioTest-\(UUID())") ?? .standard
        defaults.set("EUR", forKey: "baseCurrency")
        let workspace = Workspace(
            store: LibraryStore(folder: folder), cache: MarketCache(file: folder.appending(path: "Market.json")),
            client: MarketClient(transport: NoNetwork()), defaults: defaults)
        let state = AppState(workspace: workspace, defaults: defaults)
        workspace.open()
        if contents == "sample" { workspace.showSample() }
        if let file = environment["FOLIO_IMPORT"] { Task { state.importFiles([URL(filePath: file)]) } }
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
