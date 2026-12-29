import FolioCore
import SwiftUI

/// Takes one statement from the file to the portfolio.
struct ImportView: View {
    @Environment(AppState.self) private var state
    var session: ImportSession

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch session.step {
                case .reading:
                    ProgressView("Reading the file…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .columns:
                    ColumnsStep(session: session)
                case .review:
                    if let plan = session.plan { ReviewStep(session: session, plan: plan) }
                case .failed(let message):
                    ContentUnavailableView {
                        Label("This file cannot be imported", systemImage: "doc.questionmark")
                    } description: {
                        Text(message)
                    } actions: {
                        Link("How to export from each app", destination: AppCommands.website.appending(path: "blob/main/README.md"))
                    }
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: 860, height: 620)
        .interactiveDismissDisabled()
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.text").font(.title2).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.fileName).font(.headline).lineLimit(1).truncationMode(.middle)
                if let plan = session.plan, session.step == .review { Text(plan.source.title).foregroundStyle(.secondary) }
            }
            Spacer()
            if state.filesLeft > 0 {
                Text("\(Format.count(state.filesLeft, "file", "files")) after this one").foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if session.step == .columns, let problem = session.mapping.problem {
                Label(problem, systemImage: "info.circle").foregroundStyle(.secondary).lineLimit(2)
            }
            if session.canGoBack { Button("Back to Columns") { session.backToColumns() } }
            Spacer()
            Button(state.filesLeft > 0 ? "Stop" : "Cancel", role: .cancel) { state.cancelImports() }.keyboardShortcut(.cancelAction)
            if state.filesLeft > 0 { Button("Skip This File") { state.nextImport() } }
            switch session.step {
            case .reading, .failed: EmptyView()
            case .columns:
                Button("Continue") { session.confirmColumns() }.keyboardShortcut(.defaultAction).disabled(session.mapping.problem != nil)
            case .review:
                Button("Import") { state.finish(session) }
                    .keyboardShortcut(.defaultAction).disabled(!(session.plan?.hasChanges ?? false))
                    .accessibilityIdentifier("import")
            }
        }
        .padding(16)
    }
}
