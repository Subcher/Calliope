#if os(macOS)
import SwiftUI
import AppLogic

/// Menu « / » : affiché sous la ligne où l'on tape, au-dessus s'il n'y a pas la place.
struct SlashMenuOverlay: View {
    let editor: EditorProxy

    private let width: CGFloat = 270
    private let maxHeight: CGFloat = 320

    var body: some View {
        GeometryReader { geometry in
            if let menu = editor.slashMenu {
                let height = min(maxHeight, CGFloat(menu.commands.count) * 44 + 12)
                let x = min(max(8, menu.anchor.minX - 6), max(8, geometry.size.width - width - 8))
                let below = menu.anchor.maxY + 4
                let y = below + height <= geometry.size.height - 4 ? below : max(4, menu.anchor.minY - height - 4)
                SlashMenuList(editor: editor, menu: menu)
                    .frame(width: width, height: height)
                    .offset(x: x, y: y)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.1), value: editor.slashMenu == nil)
    }
}

private struct SlashMenuList: View {
    let editor: EditorProxy
    let menu: SlashMenuState

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(menu.commands.enumerated()), id: \.element) { index, command in
                        SlashMenuRow(command: command, isSelected: index == menu.selected)
                            .id(command)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside, var current = editor.slashMenu, current.selected != index {
                                    current.selected = index
                                    editor.slashMenu = current
                                }
                            }
                            .onTapGesture { editor.run(command) }
                    }
                }
                .padding(6)
            }
            .onChange(of: menu.selected) { _, selected in
                guard menu.commands.indices.contains(selected) else { return }
                reader.scrollTo(menu.commands[selected])
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
    }
}

private struct SlashMenuRow: View {
    let command: SlashCommand
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if case let .callout(kind) = command {
                    Text(kind.emoji).font(.system(size: 15))
                } else {
                    Image(systemName: command.symbol).font(.system(size: 14))
                }
            }
            .frame(width: 30, height: 30)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 1) {
                Text(command.title).font(.system(size: 13))
                Text(command.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: 44)
        .background(isSelected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}
#endif
