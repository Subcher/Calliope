import Foundation

/// Remet la réponse d'un modèle à la forme attendue par l'éditeur.
public enum AIMarkdown {
    public static func normalize(_ answer: String) -> String {
        joinCalloutHeaders(removingOuterFence(answer.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// Sépare le titre de niveau 1 du début : Calliope affiche le titre dans son propre champ.
    public static func splitTitle(_ text: String) -> (title: String?, body: String) {
        guard text.hasPrefix("# ") else { return (nil, text) }
        let lines = text.components(separatedBy: "\n")
        let title = lines[0].dropFirst(2)
            .replacingOccurrences(of: #"^[ ]*Séance[ ]+\d+[ ]*[:.–—-]?[ ]*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "*", with: "")
            .trimmingCharacters(in: .whitespaces)
        let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (title.isEmpty ? nil : title, body)
    }

    /// Retire le bloc de code dont certains modèles entourent toute leur réponse.
    private static func removingOuterFence(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard lines.count > 2, ["```", "```markdown", "```md"].contains(lines[0].lowercased()), lines.last == "```" else { return text }
        lines.removeFirst()
        lines.removeLast()
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `> [!note]` seul sur sa ligne, puis `> texte` (forme de GitHub) : réunis, sinon l'encadré
    /// commencerait par une ligne vide.
    private static func joinCalloutHeaders(_ text: String) -> String {
        var result: [String] = []
        for line in text.components(separatedBy: "\n") {
            if let last = result.last, isBareHeader(last), line.hasPrefix(">"), !line.contains("[!") {
                let content = line.dropFirst().trimmingCharacters(in: .whitespaces)
                result[result.count - 1] = last.trimmingCharacters(in: .whitespaces) + " " + content
            } else {
                result.append(line)
            }
        }
        return result.joined(separator: "\n")
    }

    private static func isBareHeader(_ line: String) -> Bool {
        line.range(of: #"^>[ \t]?\[![\p{L}]+\][ \t]*$"#, options: .regularExpression) != nil
    }
}
