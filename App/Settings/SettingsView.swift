import FolioCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            DataSettings().tabItem { Label("Data", systemImage: "externaldrive") }
            PriceSettings().tabItem { Label("Prices", systemImage: "dot.radiowaves.left.and.right") }
        }
        .frame(width: 500)
    }
}

private struct GeneralSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        @Bindable var workspace = state.workspace
        Form {
            Section {
                CurrencyPicker(title: "Main currency", code: $workspace.baseCurrency)
            } footer: {
                Text("Every total is shown in this currency. Amounts are converted with the exchange rate of their day.").foregroundStyle(.secondary)
            }
            Section {
                Picker("Cost of sold units", selection: $workspace.costMethod) {
                    ForEach(CostMethod.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Decides which purchase a sale is compared with, and so how the gain is split between sold and open. Tax rules differ by country.")
                    .foregroundStyle(.secondary)
            }
            Section { Toggle("Hide amounts", isOn: $state.hidesAmounts) }
        }
        .formStyle(.grouped)
        .frame(height: 330)
    }
}

private struct DataSettings: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let store = state.workspace.store
        let isSample = state.workspace.isSample
        let backups = store.backups
        Form {
            Section {
                LabeledContent("Data file") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.file]) }
                        .disabled(!FileManager.default.fileExists(atPath: store.file.path(percentEncoded: false)))
                }
                LabeledContent("Backups", value: backups.isEmpty ? "None yet" : "\(Format.count(backups.count, "day", "days")), newest from \(Format.day(backups[0].day.noon))")
            } footer: {
                Text("Your data stays in one file on this Mac. Folio keeps a copy for each of the last \(LibraryStore.backupLimit) days on which you changed something.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Save a copy") { Button("Save Backup…") { state.saveBackup() }.disabled(isSample || state.workspace.library.isEmpty) }
                LabeledContent("Go back to a copy") { Button("Restore Backup…") { state.chooseBackup() }.disabled(isSample) }
                LabeledContent("For a spreadsheet") {
                    Button("Export Transactions…") { state.exportTransactions() }.disabled(isSample || state.workspace.library.transactions.isEmpty)
                }
            }
            Section {
                LabeledContent("Sample data") {
                    if isSample {
                        Button("Close Sample") { state.leaveSample() }
                    } else {
                        Button("Show Sample") { state.showSample() }
                    }
                }
            } footer: {
                Text("Opens a made-up portfolio. Your own data comes back when you close it.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 430)
    }
}

private struct PriceSettings: View {
    var body: some View {
        Form {
            Section {
                source("Shares, ETFs and funds", "Yahoo Finance", "US shares live, many European exchanges about 15 minutes behind, funds once a day.")
                source("Crypto", "Kraken and Yahoo Finance", "Live, day and night.")
                source("Exchange rates", "European Central Bank and Yahoo Finance", "The rate of each past day, and today's rate live.")
            } footer: {
                Text(
                    "Folio sends these services the codes of what you hold, such as AAPL, and nothing else. Amounts, names and statements never leave this Mac. The prices are for information only.")
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 330)
    }

    private func source(_ title: String, _ name: String, _ detail: String) -> some View {
        LabeledContent {
            Text(name)
        } label: {
            Text(title)
            Text(detail)
        }
    }
}
