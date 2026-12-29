import FolioCore
import SwiftUI

/// The first thing to see: three ways to begin.
struct WelcomeView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
                    Text("Welcome to Folio").font(.largeTitle.weight(.bold))
                    Text("See what your shares, funds, crypto and savings are worth together, as prices move.")
                        .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                VStack(spacing: 10) {
                    Choice(
                        symbol: "square.and.arrow.down", title: "Import statements",
                        message: "Revolut, Trading 212, XTB, Interactive Brokers, Degiro, Binance, Coinbase, Kraken, or any CSV, Excel or PDF with a table. You can also drop files here."
                    ) { state.chooseFiles() }
                    Choice(symbol: "plus.circle", title: "Add an investment by hand", message: "Search for a share, fund or coin and enter what you bought.") {
                        state.addTransaction()
                    }
                    Choice(symbol: "building.columns", title: "Add a bank balance", message: "Count current and savings accounts towards your net worth.") {
                        state.addBalance()
                    }
                }
                VStack(spacing: 6) {
                    Button("Look around with sample data") { state.showSample() }.buttonStyle(.link)
                    Text("Everything stays on this Mac. Folio only asks price services for the prices of what you hold.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: 520)
            .padding(40)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Folio")
    }

    private struct Choice: View {
        var symbol: String
        var title: String
        var message: String
        var action: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 14) {
                    Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
                .card()
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.tint.opacity(isHovered ? 0.7 : 0)) }
                .contentShape(.rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
        }
    }
}

/// Shown when the save file cannot be opened. Nothing is overwritten until the user chooses.
struct RecoveryView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let isNewer = state.workspace.openProblem == .newer
        ContentUnavailableView {
            Label(isNewer ? "Update Folio to open your data" : "Your data file cannot be read", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text(
                isNewer
                    ? "It was saved by a newer version of Folio. Download the latest version and open it again."
                    : "The file may be damaged. Folio has not changed it. You can go back to a copy from an earlier day.")
        } actions: {
            if isNewer {
                Link("Download Folio", destination: AppCommands.website.appending(path: "releases/latest"))
            } else {
                ForEach(state.workspace.store.backups.prefix(3)) { backup in
                    Button("Go back to \(Format.day(backup.day.noon))") { recover(backup) }
                }
                Button("Start Empty") {
                    state.notice = Notice(
                        title: "Start with an empty Folio?", message: "The damaged file is kept in the same folder under another name.",
                        action: ("Start Empty", false, { recover(nil) }))
                }
            }
            Button("Show File in Finder") { NSWorkspace.shared.activateFileViewerSelecting([state.workspace.store.file]) }
        }
    }

    private func recover(_ backup: LibraryStore.Backup?) {
        do { try state.workspace.recover(from: backup) } catch {
            state.notice = Notice(title: "This copy cannot be read either", message: "Try an older one.")
        }
    }
}
