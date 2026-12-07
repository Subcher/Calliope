import Foundation

/// Texte lisible extrait d'une page HTML.
public struct ExtractedPage: Sendable, Equatable {
    public var title: String?
    public var text: String

    public init(title: String?, text: String) {
        self.title = title
        self.text = text
    }
}

/// Extraction du texte principal d'une page HTML, sans dépendance externe.
///
/// Stratégie volontairement simple et prévisible :
/// 1. si la page contient `<article>` ou `<main>` avec assez de texte, on ne garde que cette partie ;
/// 2. on supprime les blocs sans contenu utile (script, style, nav, header, footer, aside, form…) ;
/// 3. on remplace les balises de bloc par des sauts de ligne, on retire les autres balises ;
/// 4. on décode les entités HTML et on normalise les espaces.
public enum HTMLTextExtractor {
    /// Balises dont tout le contenu est ignoré.
    static let skippedElements: Set<String> = [
        "head", "title", "script", "style", "noscript", "svg", "nav", "header", "footer", "aside",
        "form", "iframe", "template", "button", "select", "canvas",
    ]
    /// Balises qui provoquent un saut de ligne.
    static let blockElements: Set<String> = [
        "p", "div", "br", "li", "ul", "ol", "h1", "h2", "h3", "h4", "h5", "h6",
        "tr", "table", "section", "article", "main", "blockquote", "pre", "dd", "dt", "figcaption", "hr",
    ]
    /// Taille maximale de HTML analysée (au-delà, la page est tronquée).
    static let maxHTMLLength = 2_000_000
    /// En dessous de ce nombre de caractères, le contenu de `<article>`/`<main>` est jugé insuffisant.
    static let minimumMainContentLength = 400

    public static func extract(html rawHTML: String) -> ExtractedPage {
        let html = rawHTML.count > maxHTMLLength ? String(rawHTML.prefix(maxHTMLLength)) : rawHTML
        let title = extractTitle(html)

        var text = ""
        if let main = mainContent(html) {
            text = textContent(of: main)
        }
        if text.count < minimumMainContentLength {
            text = textContent(of: html)
        }
        return ExtractedPage(title: title, text: text)
    }

    // MARK: Étapes

    static func extractTitle(_ html: String) -> String? {
        guard let open = html.range(of: "<title", options: .caseInsensitive),
              let openEnd = html.range(of: ">", range: open.upperBound..<html.endIndex),
              let close = html.range(of: "</title", options: .caseInsensitive, range: openEnd.upperBound..<html.endIndex)
        else { return nil }
        let title = normalizeWhitespace(decodeEntities(String(html[openEnd.upperBound..<close.lowerBound])))
        return title.isEmpty ? nil : title
    }

    static func mainContent(_ html: String) -> String? {
        for tag in ["article", "main"] {
            if let open = html.range(of: "<\(tag)", options: .caseInsensitive),
               let close = html.range(of: "</\(tag)", options: [.caseInsensitive, .backwards], range: open.upperBound..<html.endIndex) {
                return String(html[open.lowerBound..<close.lowerBound])
            }
        }
        return nil
    }

    /// Parcours unique du HTML qui produit le texte brut.
    static func textContent(of html: String) -> String {
        var output = ""
        output.reserveCapacity(html.count / 3)
        var index = html.startIndex
        let end = html.endIndex

        while index < end {
            let character = html[index]
            guard character == "<" else {
                output.append(character)
                index = html.index(after: index)
                continue
            }

            // Commentaire HTML.
            if html[index...].hasPrefix("<!--") {
                if let close = html.range(of: "-->", range: index..<end) {
                    index = close.upperBound
                } else {
                    index = end
                }
                continue
            }

            // Lecture du nom de balise.
            var cursor = html.index(after: index)
            var isClosing = false
            if cursor < end, html[cursor] == "/" {
                isClosing = true
                cursor = html.index(after: cursor)
            }
            let nameStart = cursor
            while cursor < end, html[cursor].isLetter || html[cursor].isNumber || html[cursor] == "-" {
                cursor = html.index(after: cursor)
            }
            let name = html[nameStart..<cursor].lowercased()
            guard !name.isEmpty || html[nameStart...].hasPrefix("!") else {
                // « < » isolé (ex. « 3 < 4 ») : on le garde comme texte.
                output.append(character)
                index = html.index(after: index)
                continue
            }
            guard let tagEnd = html.range(of: ">", range: cursor..<end) else {
                index = end
                continue
            }
            let selfClosing = html[html.index(before: tagEnd.lowerBound)] == "/"
            index = tagEnd.upperBound

            if !isClosing, !selfClosing, skippedElements.contains(name) {
                // On saute tout jusqu'à la balise fermante correspondante.
                if let close = html.range(of: "</\(name)", options: .caseInsensitive, range: index..<end),
                   let closeEnd = html.range(of: ">", range: close.upperBound..<end) {
                    index = closeEnd.upperBound
                } else {
                    index = end
                }
                output.append("\n")
                continue
            }
            if blockElements.contains(name) {
                output.append("\n")
            } else if name == "td" || name == "th" {
                output.append(" ")
            }
        }
        return normalizeLines(decodeEntities(output))
    }

    // MARK: Entités et espaces

    static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "eacute": "é", "egrave": "è", "ecirc": "ê", "euml": "ë", "agrave": "à", "acirc": "â",
        "auml": "ä", "ccedil": "ç", "icirc": "î", "iuml": "ï", "ocirc": "ô", "ouml": "ö",
        "ugrave": "ù", "ucirc": "û", "uuml": "ü", "oelig": "œ", "aelig": "æ",
        "Eacute": "É", "Egrave": "È", "Ecirc": "Ê", "Agrave": "À", "Acirc": "Â", "Ccedil": "Ç",
        "Ocirc": "Ô", "OElig": "Œ", "laquo": "«", "raquo": "»", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "hellip": "…", "ndash": "–", "mdash": "—", "copy": "©",
        "reg": "®", "deg": "°", "euro": "€", "middot": "·", "times": "×", "shy": "",
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var output = ""
        output.reserveCapacity(text.count)
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "&",
                  let semicolon = text[index...].prefix(12).firstIndex(of: ";")
            else {
                output.append(character)
                index = text.index(after: index)
                continue
            }
            let entity = text[text.index(after: index)..<semicolon]
            var replacement: String?
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                if let code = UInt32(entity.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(code) {
                    replacement = String(Character(scalar))
                }
            } else if entity.hasPrefix("#") {
                if let code = UInt32(entity.dropFirst()), let scalar = Unicode.Scalar(code) {
                    replacement = String(Character(scalar))
                }
            } else {
                replacement = namedEntities[String(entity)]
            }
            if let replacement {
                output += replacement
                index = text.index(after: semicolon)
            } else {
                output.append(character)
                index = text.index(after: index)
            }
        }
        return output
    }

    static func normalizeWhitespace(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Normalise chaque ligne et supprime les lignes vides en double.
    static func normalizeLines(_ text: String) -> String {
        var lines: [String] = []
        var previousWasEmpty = true
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = normalizeWhitespace(String(rawLine))
            if line.isEmpty {
                if !previousWasEmpty { lines.append("") }
                previousWasEmpty = true
            } else {
                lines.append(line)
                previousWasEmpty = false
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
