import Foundation

/// Mémorise la sélection au lancement d'une action IA, pour « Remplacer la sélection » plus tard.
///
/// Pendant que le modèle travaille, l'enseignant peut continuer à écrire : la plage d'origine
/// peut alors avoir bougé. On ne remplace donc que si l'on retrouve le texte d'origine,
/// sans jamais écraser autre chose.
public struct SelectionSnapshot: Sendable, Equatable {
    /// Plage en unités UTF-16 (convention de `NSTextView`).
    public var range: NSRange
    public var text: String

    public init(range: NSRange, text: String) {
        self.range = range
        self.text = text
    }

    /// Capture la sélection `range` de `document` ; `nil` si la sélection est vide.
    public init?(document: String, range: NSRange) {
        let ns = document as NSString
        guard range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
        let text = ns.substring(with: range)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.init(range: range, text: text)
    }

    /// Plage où remplacer dans `document` tel qu'il est maintenant :
    /// la plage d'origine si le texte n'y a pas bougé, sinon l'unique autre occurrence.
    /// `nil` si le texte d'origine a été modifié ou apparaît plusieurs fois (ambigu).
    public func currentRange(in document: String) -> NSRange? {
        let ns = document as NSString
        if NSMaxRange(range) <= ns.length, ns.substring(with: range) == text {
            return range
        }
        let first = ns.range(of: text, options: .literal)
        guard first.location != NSNotFound else { return nil }
        let afterFirst = NSRange(location: NSMaxRange(first), length: ns.length - NSMaxRange(first))
        let second = ns.range(of: text, options: .literal, range: afterFirst)
        return second.location == NSNotFound ? first : nil
    }
}

/// Mise en forme d'un texte inséré au curseur (réponse de l'assistant).
public enum BlockInsertion {
    /// Entoure `text` de sauts de ligne pour qu'il forme un bloc séparé du texte voisin.
    public static func text(_ text: String, before preceding: Character?, after following: Character?) -> String {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "" }
        var result = body
        if let preceding, preceding != "\n" { result = "\n\n" + result }
        if let following, following != "\n" { result += "\n\n" } else if following == nil { result += "\n" }
        return result
    }
}
