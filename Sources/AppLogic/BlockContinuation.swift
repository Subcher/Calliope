import Foundation

/// Retour dans une liste, une liste de tâches, une citation ou un encadré, comme dans Notion :
/// la ligne suivante continue le bloc ; Retour sur un élément vide en sort.
public enum BlockContinuation {
    nonisolated(unsafe) private static let pattern = try! NSRegularExpression(pattern:
        #"^([ \t]*)(?:([-*+])[ \t]+\[[ xX]\](?:[ \t]+|$)|([-*+])[ \t]+|(\d+)([.)])[ \t]+|(>[ \t]?\[![A-Za-zÀ-ÿ]+\][ \t]?)|(>)[ \t]?)"#
    )

    /// `nil` : Retour normal.
    public static func continueList(in text: String, selection: NSRange) -> TextEdit? {
        guard selection.length == 0 else { return nil }
        let ns = text as NSString
        let line = ns.lines(in: NSRange(location: selection.location, length: 0))[0]
        guard let match = pattern.firstMatch(in: text, range: line) else { return nil }
        let prefixEnd = NSMaxRange(match.range)
        // Avant la fin du préfixe (curseur au tout début de la ligne) : Retour normal.
        guard selection.location >= prefixEnd else { return nil }

        let indent = ns.substring(with: match.range(at: 1))
        let content = ns.substring(with: NSRange(location: prefixEnd, length: NSMaxRange(line) - prefixEnd))
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            // Élément vide : on sort du bloc (la ligne redevient du texte, sans retrait).
            return TextEdit(range: line, replacement: "", selection: NSRange(location: line.location, length: 0))
        }

        let next: String
        if match.range(at: 2).location != NSNotFound {
            next = indent + ns.substring(with: match.range(at: 2)) + " [ ] "
        } else if match.range(at: 3).location != NSNotFound {
            next = indent + ns.substring(with: match.range(at: 3)) + " "
        } else if match.range(at: 4).location != NSNotFound {
            let number = (Int(ns.substring(with: match.range(at: 4))) ?? 0) + 1
            next = indent + "\(number)" + ns.substring(with: match.range(at: 5)) + " "
        } else {
            // Citation, ou suite d'un encadré.
            next = "> "
        }
        let insertion = "\n" + next
        return TextEdit(
            range: selection,
            replacement: insertion,
            selection: NSRange(location: selection.location + (insertion as NSString).length, length: 0)
        )
    }
}
