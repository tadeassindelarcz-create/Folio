import FolioCore
import SwiftUI

/// Asks what each column of an unknown file means. The answer is remembered for the next file.
struct ColumnsStep: View {
    @Bindable var session: ImportSession

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("What is in each column?").font(.title3.weight(.semibold))
                Text("Folio does not know this layout yet. Check the names above the columns once, and the next file like this works by itself.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            options
            if let sheet = session.sheet { ColumnsPreview(sheet: sheet, mapping: $session.mapping) }
        }
        .padding(16)
    }

    @ViewBuilder private var options: some View {
        if session.sheets.count > 1 {
            Picker("Table", selection: $session.sheetIndex) {
                ForEach(session.sheets.indices, id: \.self) { index in
                    Text(session.sheets[index].name.isEmpty ? "Table \(index + 1)" : session.sheets[index].name).tag(index)
                }
            }
            .fixedSize()
        }
        HStack(spacing: 14) {
            if let sheet = session.sheet {
                Picker("Titles in row", selection: $session.mapping.headerRow) {
                    ForEach(0..<min(sheet.rows.count, 30), id: \.self) { Text("\($0 + 1)").tag($0) }
                }
            }
            Picker("Dates", selection: $session.mapping.dayOrder) {
                Text("Automatic").tag(DayOrder?.none)
                Text("Day first").tag(DayOrder?.some(.dayFirst))
                Text("Month first").tag(DayOrder?.some(.monthFirst))
            }
            Picker("Numbers", selection: $session.mapping.decimalMark) {
                Text("Automatic").tag(DecimalMark?.none)
                Text(verbatim: "1,234.56").tag(DecimalMark?.some(.point))
                Text(verbatim: "1.234,56").tag(DecimalMark?.some(.comma))
            }
            Picker("These are", selection: $session.mapping.assetClass) {
                ForEach(AssetClass.allCases, id: \.self) { Text($0.pluralTitle).tag($0) }
            }
            Spacer(minLength: 0)
        }
        .fixedSize()
    }
}

/// The first rows of the file, with a menu above each column.
private struct ColumnsPreview: View {
    var sheet: Sheet
    @Binding var mapping: ColumnMapping

    private static let columnWidth: CGFloat = 150

    var body: some View {
        let rows = Array(sheet.rows.dropFirst(mapping.headerRow).prefix(14))
        let width = rows.map(\.count).max() ?? 0
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ForEach(0..<width, id: \.self) { column in
                            Picker("Column \(column + 1)", selection: field(column)) {
                                Text("Not used").tag(ColumnMapping.Field?.none)
                                Divider()
                                ForEach(ColumnMapping.Field.allCases, id: \.self) { Text($0.title).tag(ColumnMapping.Field?.some($0)) }
                            }
                            .labelsHidden()
                            .frame(width: Self.columnWidth - 12)
                            .padding(6)
                        }
                    }
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(0..<width, id: \.self) { column in
                                Text(rows[row].indices.contains(column) ? rows[row][column] : "")
                                    .lineLimit(1)
                                    .fontWeight(row == 0 ? .semibold : .regular)
                                    .foregroundStyle(field(column).wrappedValue == nil ? .secondary : .primary)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .frame(width: Self.columnWidth, alignment: .leading)
                                    .background(field(column).wrappedValue == nil ? Color.clear : Color.accentColor.opacity(0.07))
                            }
                        }
                        Divider().gridCellUnsizedAxes(.horizontal)
                    }
                }
                // A small table would otherwise float in the middle. The bottom is left free for a scroll bar.
                .frame(minWidth: geometry.size.width, minHeight: max(0, geometry.size.height - 20), alignment: .topLeading)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.1)) }
    }

    private func field(_ column: Int) -> Binding<ColumnMapping.Field?> {
        Binding(
            get: { mapping.columns.first { $0.value == column }?.key },
            set: { field in
                for (known, index) in mapping.columns where index == column { mapping.columns[known] = nil }
                if let field { mapping.columns[field] = column }
            })
    }
}
