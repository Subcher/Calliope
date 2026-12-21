import Foundation

/// Reconnaissance vocale locale.
public protocol SpeechToText: Sendable {
    /// Charge le modèle (téléchargement au premier usage). Peut prendre du temps.
    func prepare() async throws
    /// Transcrit un enregistrement 16 kHz mono.
    func transcribe(_ samples: [Float]) async throws -> String
    /// Libère la mémoire occupée par le modèle.
    func unload() async
    /// Le modèle est-il chargé ?
    var isLoaded: Bool { get async }
}

public enum SpeechToTextError: Error, LocalizedError, Equatable {
    case unavailable
    case modelLoadFailed(String)
    case transcriptionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "La dictée n'est pas disponible sur cette plateforme."
        case let .modelLoadFailed(message):
            return "Impossible de charger le modèle de dictée : \(message)"
        case let .transcriptionFailed(message):
            return "La transcription a échoué : \(message)"
        }
    }
}

/// Construction du « prompt initial » de Whisper à partir du vocabulaire de l'enseignant.
///
/// Whisper conditionne sa transcription sur ce texte : les termes rares (monotype, linogravure,
/// Kandinsky…) sont alors mieux orthographiés. Le prompt est limité (≈ 224 tokens côté Whisper) ;
/// on reste prudent en caractères.
public enum WhisperPrompt {
    public static let defaultMaxCharacters = 600

    /// Découpe le vocabulaire (virgules, points-virgules ou sauts de ligne), retire doublons et vides.
    public static func terms(from vocabulary: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in vocabulary.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }) {
            let term = raw.trimmingCharacters(in: .whitespaces)
            guard !term.isEmpty, !term.hasPrefix("#") else { continue }
            if seen.insert(term.lowercased()).inserted {
                result.append(term)
            }
        }
        return result
    }

    /// Termes qui ne tiennent pas dans la limite et seront ignorés par Whisper
    /// (pour avertir dans les réglages).
    public static func omittedTerms(from vocabulary: String, maxCharacters: Int = defaultMaxCharacters) -> [String] {
        let all = terms(from: vocabulary)
        guard let prompt = build(vocabulary: vocabulary, maxCharacters: maxCharacters) else { return all }
        let kept = prompt.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
        let keptCount = kept.split(separator: ",").count
        return Array(all.dropFirst(keptCount))
    }

    /// Texte du prompt : une phrase française naturelle suivie des termes.
    /// Renvoie `nil` si le vocabulaire est vide.
    public static func build(vocabulary: String, maxCharacters: Int = defaultMaxCharacters) -> String? {
        let terms = terms(from: vocabulary)
        guard !terms.isEmpty else { return nil }
        var prompt = "Séance d'arts plastiques. Vocabulaire :"
        var first = true
        for term in terms {
            let addition = (first ? " " : ", ") + term
            if prompt.count + addition.count + 1 > maxCharacters { break }
            prompt += addition
            first = false
        }
        return first ? nil : prompt + "."
    }
}

/// Nettoyage du texte produit par Whisper.
public enum TranscriptCleaner {
    /// Phrases que Whisper « hallucine » souvent en français sur du silence ou du bruit
    /// (héritées des sous-titres de son corpus d'entraînement).
    static let knownHallucinations = [
        "sous-titres réalisés par",
        "sous-titrage st'",
        "sous-titrage société radio-canada",
        "sous-titrage fr",
        "amara.org",
        "merci d'avoir regardé",
        "abonnez-vous",
        "n'oubliez pas de vous abonner",
    ]

    public static func clean(_ text: String) -> String {
        var cleaned = removeBracketedTags(text)
        // Supprime les phrases contenant une hallucination connue.
        let sentences = splitSentences(cleaned)
        cleaned = sentences
            .filter { sentence in
                let lower = sentence.lowercased()
                return !knownHallucinations.contains { lower.contains($0) }
            }
            .joined(separator: " ")
        cleaned = cleaned
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
        // Pas d'espace avant un point ou une virgule (laissée par une annotation supprimée).
        for punctuation in [".", ","] {
            cleaned = cleaned.replacingOccurrences(of: " " + punctuation, with: punctuation)
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Retire les annotations non verbales du type [Musique], (rires), *applaudissements*.
    static func removeBracketedTags(_ text: String) -> String {
        var output = ""
        var depth = 0
        for character in text {
            switch character {
            case "[": depth += 1
            case "]": depth = max(0, depth - 1)
            default:
                if depth == 0 { output.append(character) }
            }
        }
        // Parenthèses : seulement si elles contiennent un seul mot en minuscules (« (rires) »).
        var result = ""
        var index = output.startIndex
        while index < output.endIndex {
            if output[index] == "(", let close = output[index...].firstIndex(of: ")") {
                let inside = output[output.index(after: index)..<close]
                if !inside.isEmpty, !inside.contains(" "), inside == inside.lowercased(), inside.allSatisfy(\.isLetter) {
                    index = output.index(after: close)
                    continue
                }
            }
            result.append(output[index])
            index = output.index(after: index)
        }
        return result
    }

    /// Découpe en phrases : une ponctuation finale suivie d'un espace (ou de la fin du texte).
    /// « Amara.org » ou « 3.5 » ne sont donc pas coupés.
    static func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let isFinal = character == "." || character == "!" || character == "?" || character == "…"
            let nextIsBoundary = index + 1 == characters.count || characters[index + 1].isWhitespace
            if isFinal, nextIsBoundary {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { sentences.append(rest) }
        return sentences.filter { !$0.isEmpty }
    }

    /// Prépare l'insertion au curseur : ajoute une espace si le texte précédent n'en finit pas par une.
    public static func textForInsertion(_ transcript: String, after precedingCharacter: Character?) -> String {
        guard !transcript.isEmpty else { return "" }
        guard let precedingCharacter, !precedingCharacter.isWhitespace, precedingCharacter != "(" else {
            return transcript
        }
        return " " + transcript
    }
}
