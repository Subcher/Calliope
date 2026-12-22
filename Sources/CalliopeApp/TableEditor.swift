#if os(macOS)
import SwiftUI
import AppLogic

/// Fenêtre d'un tableau : modifier les cases, ajouter ou supprimer lignes et colonnes.
struct TableEditorView: View {
    let request: TableEditRequest
    let onSave: (MarkdownTable) -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void

    @State private var table: MarkdownTable
    /// Couleurs et police communes à toutes les cases.
    @State private var style: ColorStyle

    init(request: TableEditRequest, onSave: @escaping (MarkdownTable) -> Void, onDelete: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.request = request
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        let separated = request.table.separatingStyle()
        _table = State(initialValue: separated.table)
        _style = State(initialValue: separated.style)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Tableau").font(.headline)
                Spacer()
                Menu("Police : \(style.font.map { EditorFont.title($0) } ?? "système")") {
                    ForEach(EditorFont.suggestions) { choice in
                        Button(choice.title) { style.font = choice.id == EditorFont.system ? nil : choice.id }
                    }
                }
                .fixedSize()
                .help("Police de tout le tableau")
            }
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow {
                        Color.clear.frame(width: 24, height: 1)
                        ForEach(0..<table.columnCount, id: \.self) { column in
                            HStack(spacing: 2) {
                                TextField("Titre", text: headerBinding(column))
                                    .textFieldStyle(.roundedBorder)
                                    .fontWeight(.semibold)
                                columnMenu(column)
                            }
                            .frame(width: 170)
                        }
                    }
                    ForEach(0..<table.rows.count, id: \.self) { row in
                        GridRow {
                            rowMenu(row)
                            ForEach(0..<table.columnCount, id: \.self) { column in
                                TextField("", text: cellBinding(row, column))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 170)
                            }
                        }
                    }
                }
                .padding(4)
            }
            .frame(minHeight: 220, maxHeight: 480)

            HStack {
                Button("+ Ligne") { table.addRow() }
                Button("+ Colonne") { table.addColumn() }
                Spacer()
                Button("Supprimer le tableau", role: .destructive, action: onDelete)
                Button("Annuler", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Valider") { onSave(table.applying(style)) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 720)
    }

    private func columnMenu(_ column: Int) -> some View {
        Menu {
            Button("Insérer une colonne à gauche") { table.addColumn(at: column) }
            Button("Insérer une colonne à droite") { table.addColumn(at: column + 1) }
            Divider()
            Button("Supprimer la colonne") { table.removeColumn(at: column) }
                .disabled(table.columnCount <= 1)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Actions sur la colonne")
    }

    private func rowMenu(_ row: Int) -> some View {
        Menu {
            Button("Insérer une ligne au-dessus") { table.addRow(at: row) }
            Button("Insérer une ligne au-dessous") { table.addRow(at: row + 1) }
            Divider()
            Button("Supprimer la ligne") { table.removeRow(at: row) }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Actions sur la ligne")
        .frame(width: 24)
    }

    // Liaisons qui ne plantent pas si une ligne ou une colonne vient d'être supprimée.

    private func headerBinding(_ column: Int) -> Binding<String> {
        Binding(
            get: { table.header.indices.contains(column) ? table.header[column] : "" },
            set: { value in
                guard table.header.indices.contains(column) else { return }
                table.header[column] = value
            }
        )
    }

    private func cellBinding(_ row: Int, _ column: Int) -> Binding<String> {
        Binding(
            get: {
                guard table.rows.indices.contains(row), table.rows[row].indices.contains(column) else { return "" }
                return table.rows[row][column]
            },
            set: { value in
                guard table.rows.indices.contains(row), table.rows[row].indices.contains(column) else { return }
                table.rows[row][column] = value
            }
        )
    }
}
#endif
