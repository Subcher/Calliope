#if os(macOS)
import SwiftUI
import AppLogic

/// Barre de mise en forme qui apparaît au-dessus du texte sélectionné, comme dans Notion.
struct FormatToolbarOverlay: View {
    let editor: EditorProxy

    /// Largeur approximative de la barre, pour ne pas la faire déborder de l'éditeur.
    private let estimatedWidth: CGFloat = 480
    private let height: CGFloat = 34

    var body: some View {
        GeometryReader { geometry in
            if let frame = editor.selectionFrame {
                let x = min(max(8, frame.minX - 4), max(8, geometry.size.width - estimatedWidth - 8))
                let above = frame.minY - height - 6
                let y = above >= 4 ? above : frame.maxY + 6
                FormatToolbar(editor: editor)
                    .fixedSize()
                    .offset(x: x, y: y)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: editor.selectionFrame == nil)
    }
}

struct FormatToolbar: View {
    let editor: EditorProxy
    @State private var showsColors = false

    var body: some View {
        // Relu à chaque modification du texte, pour l'état des boutons.
        let _ = editor.revision
        HStack(spacing: 2) {
            Menu {
                ForEach(BlockKind.allCases, id: \.self) { kind in
                    Button(kind.title) { editor.setBlock(kind) }
                }
            } label: {
                Text(editor.blockKind.title)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Transformer en…")

            divider
            Menu {
                ForEach(EditorFont.suggestions) { choice in
                    Button(choice.title) { editor.setFont(choice.id) }
                }
                Divider()
                Menu("Autres polices") {
                    ForEach(EditorFont.others) { choice in
                        Button(choice.title) { editor.setFont(choice.id) }
                    }
                }
            } label: {
                Text(EditorFont.title(editor.selectedFont))
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: 150)
            .help("Police du texte sélectionné")

            divider
            styleButton(.bold, symbol: "bold", help: "Gras (⌘B)")
            styleButton(.italic, symbol: "italic", help: "Italique (⌘I)")
            styleButton(.strikethrough, symbol: "strikethrough", help: "Barré (⌘⇧S)")
            styleButton(.code, symbol: "chevron.left.forwardslash.chevron.right", help: "Code (⌘E)")
            divider

            Button {
                showsColors.toggle()
            } label: {
                HStack(spacing: 2) {
                    Text("A").font(.system(size: 14, weight: .semibold)).underline()
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .frame(height: 24)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .help("Couleur du texte et du fond")
            .popover(isPresented: $showsColors, arrowEdge: .bottom) {
                ColorMenu(editor: editor) { showsColors = false }
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }

    private var divider: some View {
        Divider().frame(height: 18).padding(.horizontal, 2)
    }

    private func styleButton(_ style: InlineStyle, symbol: String, help: String) -> some View {
        let active = editor.isApplied(style)
        return Button {
            editor.toggle(style)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 24)
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .background(active ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .help(help)
    }
}

/// Palette de couleurs (texte et fond), dans une bulle sous le bouton « A ».
struct ColorMenu: View {
    let editor: EditorProxy
    let done: () -> Void

    private let columns = Array(repeating: GridItem(.fixed(30), spacing: 6), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Couleur du texte").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                swatch(name: "Par défaut", text: nil, background: nil) { editor.setColor(.text(nil)) }
                ForEach(ColorPalette.text) { entry in
                    swatch(name: entry.name, text: entry.light, background: nil) { editor.setColor(.text(entry.light)) }
                }
            }
            Text("Couleur de fond").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                swatch(name: "Par défaut", text: nil, background: nil) { editor.setColor(.background(nil)) }
                ForEach(ColorPalette.background) { entry in
                    swatch(name: entry.name, text: nil, background: entry.light) { editor.setColor(.background(entry.light)) }
                }
            }
        }
        .padding(12)
    }

    private func swatch(name: String, text: String?, background: String?, action: @escaping () -> Void) -> some View {
        Button {
            action()
            done()
            editor.focus()
        } label: {
            Text("A")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(text.flatMap { MarkdownHighlighter.color($0, background: false) }.map { Color(nsColor: $0) } ?? .primary)
                .frame(width: 28, height: 28)
                .background(
                    background.flatMap { MarkdownHighlighter.color($0, background: true) }.map { Color(nsColor: $0) } ?? .clear,
                    in: RoundedRectangle(cornerRadius: 5)
                )
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
    }
}
#endif
