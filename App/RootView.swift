import FolioCore
import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var state
    @Environment(\.undoManager) private var undoManager
    @State private var isDropTargeted = false

    var body: some View {
        @Bindable var state = state
        Group {
            if state.workspace.openProblem != nil {
                RecoveryView()
            } else {
                NavigationSplitView {
                    SidebarView().navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 340)
                } detail: {
                    NavigationStack(path: $state.path) {
                        PlaceView(place: state.place ?? .overview)
                            .navigationDestination(for: HoldingLink.self) { HoldingView(id: $0.id) }
                    }
                    .toolbar { MainToolbar(state: state) }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    state.importFiles(urls)
                    return true
                } isTargeted: { isDropTargeted = $0 }
                .overlay { if isDropTargeted { DropHint() } }
            }
        }
        .sheet(item: $state.sheet) { SheetContent(sheet: $0) }
        .alert(state.notice?.title ?? "", isPresented: isShowingNotice, presenting: state.notice) { notice in
            if let action = notice.action {
                Button(action.title, role: action.isDestructive ? .destructive : nil, action: action.run)
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK") {}
            }
        } message: { Text($0.message) }
        .onChange(of: undoManager, initial: true) { state.undoManager = undoManager }
        .onAppear { state.windowAppeared() }
    }

    private var isShowingNotice: Binding<Bool> {
        Binding(get: { state.notice != nil }, set: { if !$0 { state.notice = nil } })
    }
}

/// Shows the page that is chosen in the sidebar.
private struct PlaceView: View {
    @Environment(AppState.self) private var state
    var place: Place

    var body: some View {
        if state.workspace.library.isEmpty {
            WelcomeView()
        } else {
            switch place {
            case .overview: OverviewView()
            case .holdings: HoldingsView()
            case .activity: ActivityView()
            case .account(let id): AccountView(id: id).id(id)
            }
        }
    }
}

private struct SheetContent: View {
    var sheet: ActiveSheet

    var body: some View {
        switch sheet {
        case .transaction(let draft): TransactionEditor(draft: draft)
        case .account(let account): AccountEditor(account: account)
        case .balance(let entry, let account): BalanceEditor(entry: entry, account: account)
        case .instrument(let instrument): InstrumentEditor(instrument: instrument)
        case .importing(let session):
            ImportView(session: session).id(ObjectIdentifier(session))
                .onAppear { AppState.log.notice("Import on screen") }
        }
    }
}

private struct MainToolbar: ToolbarContent {
    var state: AppState

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                state.hidesAmounts.toggle()
            } label: {
                Label(state.hidesAmounts ? "Show Amounts" : "Hide Amounts", systemImage: state.hidesAmounts ? "eye.slash" : "eye")
            }
            .help(state.hidesAmounts ? "Show amounts" : "Hide amounts, for instance while you share your screen")
            Menu {
                Button("Add Investment…", systemImage: "plus.circle") { state.addTransaction() }
                Button("Add Bank Balance…", systemImage: "building.columns") { state.addBalance() }
                Button("Add Account…", systemImage: "folder.badge.plus") { state.addAccount() }
                Divider()
                Button("Import Statements…", systemImage: "square.and.arrow.down") { state.chooseFiles() }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .help("Add an investment or a balance, or import a statement")
            .accessibilityIdentifier("add-menu")
        }
    }
}

/// Covers the window while a file is dragged over it.
private struct DropHint: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .strokeBorder(.tint, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 40)).foregroundStyle(.tint)
                    Text("Drop statements to import them").font(.title2.weight(.semibold))
                    Text("CSV, Excel or PDF").foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .allowsHitTesting(false)
    }
}
