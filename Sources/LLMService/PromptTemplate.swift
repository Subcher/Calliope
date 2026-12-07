import Foundation

/// Un template de prompt chargé depuis un fichier Markdown modifiable.
///
/// Format du fichier :
///
/// ```markdown
/// ---
/// titre: Structurer en séance
/// description: Transforme des idées en vrac en séance complète.
/// temperature: 0.4
/// ---
/// Voici mes notes :
///
/// {{texte}}
///
/// {{#si document}}
/// Contexte (document complet) :
/// {{document}}
/// {{/si}}
/// ```
///
/// - L'en-tête entre `---` est facultatif ; chaque ligne est `clé: valeur`.
///   Clés reconnues : `titre`, `description`, `temperature`. Les autres sont conservées dans `metadata`.
/// - `{{nom}}` est remplacé par la variable correspondante.
/// - `{{#si nom}} … {{/si}}` n'est conservé que si la variable `nom` est fournie et non vide.
public struct PromptTemplate: Sendable, Equatable, Identifiable {
    /// Identifiant = nom du fichier sans extension (« structurer », « adapter-niveau »…).
    public var id: String
    public var title: String
    public var summary: String?
    public var temperature: Double?
    public var metadata: [String: String]
    public var body: String

    public init(id: String, title: String? = nil, summary: String? = nil, temperature: Double? = nil, metadata: [String: String] = [:], body: String) {
        self.id = id
        self.title = title ?? id
        self.summary = summary
        self.temperature = temperature
        self.metadata = metadata
        self.body = body
    }

    // MARK: Analyse

    /// Analyse le contenu d'un fichier de template.
    public static func parse(id: String, source: String) throws -> PromptTemplate {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n")
        var metadata: [String: String] = [:]
        var body = text

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
                throw TemplateError.unterminatedHeader(id: id)
            }
            for line in lines[1..<end] {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                guard let colon = trimmed.firstIndex(of: ":") else {
                    throw TemplateError.invalidHeaderLine(id: id, line: String(trimmed))
                }
                let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                var value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
                    value = String(value.dropFirst().dropLast())
                }
                metadata[key] = value
            }
            body = lines[(end + 1)...].joined(separator: "\n")
        }

        var temperature: Double?
        if let raw = metadata["temperature"] {
            guard let value = Double(raw.replacingOccurrences(of: ",", with: ".")), (0...2).contains(value) else {
                throw TemplateError.invalidTemperature(id: id, value: raw)
            }
            temperature = value
        }

        let template = PromptTemplate(
            id: id,
            title: metadata["titre"] ?? metadata["title"],
            summary: metadata["description"],
            temperature: temperature,
            metadata: metadata,
            body: body.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        // Vérifie dès le chargement que les blocs conditionnels sont bien formés.
        _ = try template.segments()
        return template
    }

    // MARK: Variables

    /// Toutes les variables utilisées en dehors des blocs `{{#si}}` (donc obligatoires).
    public var requiredVariables: Set<String> {
        guard let segments = try? segments() else { return [] }
        var names = Set<String>()
        for case let .variable(name) in segments { names.insert(name) }
        return names
    }

    /// Remplit le template. Lève `TemplateError.missingVariables` si une variable obligatoire manque.
    public func render(_ variables: [String: String]) throws -> String {
        let missing = requiredVariables.filter { variables[$0] == nil }
        guard missing.isEmpty else {
            throw TemplateError.missingVariables(id: id, names: missing.sorted())
        }
        let output = try Self.render(segments(), variables: variables)
        return Self.collapseBlankLines(output).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Moteur

    indirect enum Segment: Equatable {
        case text(String)
        case variable(String)
        case conditional(name: String, content: [Segment])
    }

    func segments() throws -> [Segment] {
        var index = body.startIndex
        let result = try Self.parseSegments(body, index: &index, templateID: id, openBlock: nil)
        return result
    }

    private static func parseSegments(_ source: String, index: inout String.Index, templateID: String, openBlock: String?) throws -> [Segment] {
        var segments: [Segment] = []
        var buffer = ""
        while index < source.endIndex {
            guard source[index...].hasPrefix("{{"),
                  let close = source[index...].range(of: "}}")
            else {
                buffer.append(source[index])
                index = source.index(after: index)
                continue
            }
            let tag = source[source.index(index, offsetBy: 2)..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            index = close.upperBound

            if tag.hasPrefix("#si ") {
                if !buffer.isEmpty { segments.append(.text(buffer)); buffer = "" }
                let name = tag.dropFirst(4).trimmingCharacters(in: .whitespaces)
                let inner = try parseSegments(source, index: &index, templateID: templateID, openBlock: name)
                segments.append(.conditional(name: name, content: inner))
            } else if tag == "/si" {
                guard openBlock != nil else { throw TemplateError.unbalancedBlock(id: templateID) }
                if !buffer.isEmpty { segments.append(.text(buffer)) }
                return segments
            } else if isValidVariableName(tag) {
                if !buffer.isEmpty { segments.append(.text(buffer)); buffer = "" }
                segments.append(.variable(tag))
            } else {
                // Accolades qui ne forment pas une variable : on les garde telles quelles.
                buffer += "{{\(tag)}}"
            }
        }
        if openBlock != nil { throw TemplateError.unbalancedBlock(id: templateID) }
        if !buffer.isEmpty { segments.append(.text(buffer)) }
        return segments
    }

    private static func isValidVariableName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    private static func render(_ segments: [Segment], variables: [String: String]) -> String {
        var output = ""
        for segment in segments {
            switch segment {
            case let .text(text):
                output += text
            case let .variable(name):
                output += variables[name] ?? ""
            case let .conditional(name, content):
                let value = variables[name]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !value.isEmpty {
                    output += render(content, variables: variables)
                }
            }
        }
        return output
    }

    /// Réduit les suites de plus de deux sauts de ligne (laissées par les blocs supprimés).
    private static func collapseBlankLines(_ text: String) -> String {
        var result = ""
        var newlineRun = 0
        for character in text {
            if character == "\n" {
                newlineRun += 1
                if newlineRun <= 2 { result.append(character) }
            } else {
                newlineRun = 0
                result.append(character)
            }
        }
        return result
    }
}

public enum TemplateError: Error, LocalizedError, Equatable {
    case unterminatedHeader(id: String)
    case invalidHeaderLine(id: String, line: String)
    case invalidTemperature(id: String, value: String)
    case unbalancedBlock(id: String)
    case missingVariables(id: String, names: [String])
    case notFound(id: String)
    case unreadable(id: String, message: String)

    public var errorDescription: String? {
        switch self {
        case let .unterminatedHeader(id):
            return "Template « \(id) » : l'en-tête commence par --- mais n'est pas refermé."
        case let .invalidHeaderLine(id, line):
            return "Template « \(id) » : ligne d'en-tête invalide « \(line) » (attendu : clé: valeur)."
        case let .invalidTemperature(id, value):
            return "Template « \(id) » : température invalide « \(value) » (attendu : nombre entre 0 et 2)."
        case let .unbalancedBlock(id):
            return "Template « \(id) » : bloc {{#si …}} / {{/si}} mal fermé."
        case let .missingVariables(id, names):
            return "Template « \(id) » : variables manquantes : \(names.joined(separator: ", "))."
        case let .notFound(id):
            return "Template « \(id) » introuvable dans le dossier des templates."
        case let .unreadable(_, message):
            return message
        }
    }
}
