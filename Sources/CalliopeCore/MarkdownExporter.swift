import Foundation

/// Vue « valeur » d'une séance, indépendante de la persistance, pour l'export.
public struct SessionExport: Sendable, Equatable {
    public struct VariantExport: Sendable, Equatable {
        public var groupName: String
        public var groupDescription: String
        public var content: String

        public init(groupName: String, groupDescription: String, content: String) {
            self.groupName = groupName
            self.groupDescription = groupDescription
            self.content = content
        }
    }

    public var title: String
    public var master: String
    public var variants: [VariantExport]

    public init(title: String, master: String, variants: [VariantExport] = []) {
        self.title = title
        self.master = master
        self.variants = variants
    }
}

/// Export Markdown d'une séance (maître + variantes éventuelles).
public enum MarkdownExporter {
    /// Produit un document Markdown unique.
    public static func render(_ session: SessionExport, includeVariants: Bool = true) -> String {
        var parts: [String] = []
        let master = session.master.trimmingCharacters(in: .whitespacesAndNewlines)
        // Si la séance commence déjà par son titre, on ne le duplique pas.
        if !master.hasPrefix("# ") {
            parts.append("# \(session.title)")
        }
        parts.append(master)

        if includeVariants {
            for variant in session.variants {
                parts.append("---")
                parts.append("## Variante : \(variant.groupName)")
                let description = variant.groupDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                if !description.isEmpty {
                    let quoted = description
                        .split(separator: "\n", omittingEmptySubsequences: false)
                        .map { "> \($0)" }
                        .joined(separator: "\n")
                    parts.append(quoted)
                }
                parts.append(demoteHeadings(variant.content.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// Nom de fichier sûr à partir d'un titre (« Séance 3 : Kandinsky » → « Seance-3-Kandinsky.md »).
    public static func fileName(for title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        let allowed = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII ? Character(scalar) : "-"
        }
        let collapsed = String(allowed)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        let base = collapsed.isEmpty ? "seance" : String(collapsed.prefix(80))
        return base + ".md"
    }

    /// Décale les titres d'un niveau pour qu'une variante s'imbrique sous « ## Variante ».
    static func demoteHeadings(_ markdown: String) -> String {
        var inCodeBlock = false
        return markdown
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                if line.hasPrefix("```") { inCodeBlock.toggle() }
                guard !inCodeBlock, line.hasPrefix("#") else { return String(line) }
                let hashes = line.prefix(while: { $0 == "#" }).count
                guard hashes < 6, line.dropFirst(hashes).first == " " else { return String(line) }
                return "#" + line
            }
            .joined(separator: "\n")
    }
}
