import Foundation
import LLMService

/// Une source utilisée pour la synthèse, numérotée comme dans le texte ([1], [2]…).
public struct ResearchSource: Sendable, Equatable, Identifiable {
    public enum Origin: Sendable, Equatable {
        /// Texte extrait de la page elle-même.
        case page
        /// La page n'a pas pu être lue : on utilise l'extrait fourni par le moteur.
        case snippet(reason: String)
    }

    public var id: Int { number }
    public var number: Int
    public var title: String
    public var url: URL
    public var text: String
    public var origin: Origin
}

/// Résultat final d'une recherche.
public struct ResearchReport: Sendable, Equatable {
    public var query: String
    /// Synthèse rédigée par le LLM (avec citations [n]).
    public var summary: String
    public var sources: [ResearchSource]
    /// Numéros cités dans la synthèse qui ne correspondent à aucune source (signe d'hallucination).
    public var invalidCitations: [Int]
    /// Sources fournies au modèle mais jamais citées.
    public var uncitedSources: [Int]

    /// Synthèse + liste des sources, prête à être insérée dans une séance.
    public var markdown: String {
        var lines = [summary.trimmingCharacters(in: .whitespacesAndNewlines), "", "### Sources"]
        for source in sources {
            lines.append("\(source.number). [\(source.title)](\(source.url.absoluteString))")
        }
        return lines.joined(separator: "\n")
    }
}

/// Étapes publiées pendant la recherche, pour un affichage progressif.
public enum ResearchEvent: Sendable, Equatable {
    case searching(query: String)
    case results([SearchResult])
    case sourceReady(ResearchSource)
    case summaryDelta(String)
    case completed(ResearchReport)
}

/// Pipeline : requête → résultats → récupération et nettoyage des pages → synthèse locale citée.
///
/// Seule la requête est envoyée au moteur de recherche ; la lecture des pages et la synthèse
/// se font localement (le LLM tourne sur la machine).
public struct ResearchPipeline: Sendable {
    public var search: SearchProvider
    public var fetcher: PageFetcher
    public var llm: LLMProvider
    public var library: TemplateLibrary
    public var model: String
    public var contextLength: Int?
    public var maxResults: Int
    public var maxCharactersPerPage: Int

    public init(
        search: SearchProvider,
        fetcher: PageFetcher,
        llm: LLMProvider,
        library: TemplateLibrary,
        model: String,
        contextLength: Int? = 16_384,
        maxResults: Int = 5,
        maxCharactersPerPage: Int = 6000
    ) {
        self.search = search
        self.fetcher = fetcher
        self.llm = llm
        self.library = library
        self.model = model
        self.contextLength = contextLength
        self.maxResults = maxResults
        self.maxCharactersPerPage = maxCharactersPerPage
    }

    public func run(query rawQuery: String) -> AsyncThrowingStream<ResearchEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let query = try SearchQueryPolicy.validated(rawQuery)
                    continuation.yield(.searching(query: query))

                    let results = try await search.search(query: query, maxResults: maxResults)
                    continuation.yield(.results(results))
                    guard !results.isEmpty else {
                        throw SearchError.provider("Aucun résultat pour « \(query) ».")
                    }

                    let sources = await fetchSources(results)
                    for source in sources { continuation.yield(.sourceReady(source)) }
                    try Task.checkCancellation()

                    let prompt = try PromptBuilder(library: library).build(
                        templateID: PromptBuilder.researchTemplateID,
                        variables: ["requete": query, "sources": Self.formatSources(sources)]
                    )
                    var summary = ""
                    for try await chunk in llm.streamCompletion(prompt.request(model: model, contextLength: contextLength)) {
                        summary += chunk
                        continuation.yield(.summaryDelta(chunk))
                    }

                    let cited = Self.citations(in: summary)
                    let valid = Set(sources.map(\.number))
                    let report = ResearchReport(
                        query: query,
                        summary: summary,
                        sources: sources,
                        invalidCitations: cited.subtracting(valid).sorted(),
                        uncitedSources: valid.subtracting(cited).sorted()
                    )
                    continuation.yield(.completed(report))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Récupère les pages en parallèle, en conservant l'ordre du moteur de recherche.
    func fetchSources(_ results: [SearchResult]) async -> [ResearchSource] {
        let limit = maxCharactersPerPage
        let fetcher = self.fetcher
        var sources = [ResearchSource?](repeating: nil, count: results.count)
        await withTaskGroup(of: (Int, ResearchSource).self) { group in
            for (offset, result) in results.enumerated() {
                group.addTask {
                    let number = offset + 1
                    do {
                        let page = try await fetcher.fetch(result.url)
                        let text = page.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard text.count >= 200 else {
                            throw PageFetchError.unsupportedContentType("page presque vide")
                        }
                        return (offset, ResearchSource(
                            number: number,
                            title: result.title,
                            url: result.url,
                            text: Self.truncate(text, to: limit),
                            origin: .page
                        ))
                    } catch {
                        let reason = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                        return (offset, ResearchSource(
                            number: number,
                            title: result.title,
                            url: result.url,
                            text: Self.truncate(result.snippet, to: limit),
                            origin: .snippet(reason: reason)
                        ))
                    }
                }
            }
            for await (offset, source) in group {
                sources[offset] = source
            }
        }
        return sources.compactMap { $0 }
    }

    // MARK: Fonctions pures (testées)

    /// Mise en forme des sources pour le prompt.
    static func formatSources(_ sources: [ResearchSource]) -> String {
        sources.map { source in
            "[\(source.number)] \(source.title) — \(source.url.absoluteString)\n<<<\n\(source.text)\n>>>"
        }
        .joined(separator: "\n\n")
    }

    /// Numéros de sources cités sous la forme [1], [2][3] ou [1, 2].
    static func citations(in text: String) -> Set<Int> {
        var numbers = Set<Int>()
        var index = text.startIndex
        while let open = text[index...].firstIndex(of: "[") {
            guard let close = text[open...].firstIndex(of: "]") else { break }
            let inside = text[text.index(after: open)..<close]
            let parts = inside.split(whereSeparator: { $0 == "," || $0 == ";" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let values = parts.compactMap(Int.init)
            // On ne retient que les crochets composés uniquement de numéros (évite les liens Markdown).
            if !parts.isEmpty, values.count == parts.count {
                numbers.formUnion(values)
            }
            index = text.index(after: open)
        }
        return numbers
    }

    /// Tronque à `limit` caractères, de préférence à la fin d'une phrase.
    static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let prefix = text.prefix(limit)
        if let lastStop = prefix.lastIndex(where: { $0 == "." || $0 == "\n" }),
           prefix.distance(from: prefix.startIndex, to: lastStop) > limit / 2 {
            return String(prefix[...lastStop]) + " […]"
        }
        return String(prefix) + " […]"
    }
}
