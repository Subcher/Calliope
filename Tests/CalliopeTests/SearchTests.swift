import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import CalliopeCore
import LLMService
@testable import SearchService

@Suite("Recherche web")
struct SearchTests {
    // MARK: Politique de requête

    @Test func queryIsNormalizedAndLengthLimited() throws {
        #expect(try SearchQueryPolicy.validated("  Kandinsky\n cercles   concentriques ") == "Kandinsky cercles concentriques")
        #expect(throws: SearchError.emptyQuery) { try SearchQueryPolicy.validated(" \n ") }
        let long = String(repeating: "mot ", count: 100)
        #expect(throws: SearchError.queryTooLong(limit: SearchQueryPolicy.maxLength)) {
            try SearchQueryPolicy.validated(long)
        }
    }

    // MARK: Tavily

    @Test func tavilySendsOnlyTheQueryAndDecodesResults() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: """
            {"query":"monotype","results":[
              {"title":"Le monotype","url":"https://exemple.fr/monotype","content":"Technique d'impression unique.","score":0.9},
              {"title":"","url":"https://autre.fr/page","content":"Autre","score":0.5},
              {"title":"Doublon","url":"https://exemple.fr/monotype","content":"x","score":0.4},
              {"title":"FTP","url":"ftp://exemple.fr/f","content":"x","score":0.3}
            ],"response_time":0.5}
            """)
        }
        let secrets = InMemorySecretStore([SecretKeys.tavilyAPIKey: "tvly-TEST"])
        let provider = TavilySearchProvider(secrets: secrets, http: http)
        let results = try await provider.search(query: "monotype   école", maxResults: 5)

        #expect(results.map(\.url.absoluteString) == ["https://exemple.fr/monotype", "https://autre.fr/page"])
        #expect(results[0].title == "Le monotype")
        #expect(results[1].title == "autre.fr") // titre vide → nom de domaine

        let request = try #require(http.recordedRequests.first)
        #expect(request.url == TavilySearchProvider.endpoint)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tvly-TEST")
        let bodyData = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(body["query"] as? String == "monotype école")
        #expect(body["max_results"] as? Int == 5)
        // Confidentialité : aucun autre champ textuel que la requête.
        let textFields = body.compactMap { $0.value as? String }
        #expect(Set(textFields) == ["monotype école", "basic"])
    }

    @Test func tavilyRequiresAKey() async {
        let http = FakeHTTPClient { _ in .init(body: "{}") }
        let provider = TavilySearchProvider(secrets: InMemorySecretStore(), http: http)
        await #expect(throws: SearchError.missingAPIKey) {
            _ = try await provider.search(query: "collage", maxResults: 3)
        }
        #expect(http.recordedRequests.isEmpty)
    }

    @Test func tavilyMapsHTTPErrors() async {
        let unauthorized = TavilySearchProvider(
            secrets: InMemorySecretStore([SecretKeys.tavilyAPIKey: "mauvaise"]),
            http: FakeHTTPClient { _ in .init(status: 401, body: #"{"detail":"Unauthorized"}"#) }
        )
        await #expect(throws: SearchError.invalidAPIKey) {
            _ = try await unauthorized.search(query: "collage", maxResults: 3)
        }
        let limited = TavilySearchProvider(
            secrets: InMemorySecretStore([SecretKeys.tavilyAPIKey: "k"]),
            http: FakeHTTPClient { _ in .init(status: 429, body: "") }
        )
        await #expect(throws: SearchError.rateLimited) {
            _ = try await limited.search(query: "collage", maxResults: 3)
        }
    }

    // MARK: Extraction HTML

    @Test func extractsReadableTextFromHTML() {
        let html = """
        <!DOCTYPE html><html><head><title>Le cercle chromatique &amp; les couleurs</title>
        <style>body { color: red }</style><script>var x = "<p>piège</p>";</script></head>
        <body><nav><a href="/">Accueil</a> | <a href="/plan">Plan du site</a></nav>
        <header>Bandeau</header>
        <h1>Le cercle chromatique</h1>
        <p>Les couleurs <b>primaires</b> sont le cyan, le magenta et le jaune.</p>
        <!-- commentaire -->
        <ul><li>Complémentaires&nbsp;: opposées</li><li>Itten, 1961 &#8211; l&#39;art de la couleur</li></ul>
        <p>3 &lt; 4 et 5 > 2</p>
        <footer>© 2026 Mentions légales</footer>
        </body></html>
        """
        let page = HTMLTextExtractor.extract(html: html)
        #expect(page.title == "Le cercle chromatique & les couleurs")
        #expect(page.text.contains("Les couleurs primaires sont le cyan, le magenta et le jaune."))
        #expect(page.text.contains("Complémentaires : opposées"))
        #expect(page.text.contains("Itten, 1961 – l'art de la couleur"))
        #expect(page.text.contains("3 < 4 et 5 > 2"))
        #expect(!page.text.contains("piège"))
        #expect(!page.text.contains("color: red"))
        #expect(!page.text.contains("Plan du site"))
        #expect(!page.text.contains("Mentions légales"))
        #expect(!page.text.contains("commentaire"))
        #expect(!page.text.contains("\n\n\n"))
    }

    @Test func prefersArticleContentWhenSubstantial() {
        let article = String(repeating: "Henri Matisse découpe des gouaches. ", count: 20)
        let html = "<body><div>Menu latéral très bavard</div><article><p>\(article)</p></article><div>Publicité</div></body>"
        let page = HTMLTextExtractor.extract(html: html)
        #expect(page.text.hasPrefix("Henri Matisse"))
        #expect(!page.text.contains("Publicité"))

        // Article trop court : on garde toute la page.
        let short = HTMLTextExtractor.extract(html: "<body><p>Intro utile</p><article>Bref</article></body>")
        #expect(short.text.contains("Intro utile"))
    }

    @Test func pageFetcherRejectsNonWebSchemesAndDecodesHTML() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: "<html><title>T</title><body><p>Bonjour</p></body></html>", headers: ["Content-Type": "text/html; charset=utf-8"])
        }
        let fetcher = HTTPPageFetcher(http: http)
        let page = try await fetcher.fetch(URL(string: "https://exemple.fr")!)
        #expect(page.title == "T")
        #expect(page.text == "Bonjour")
        await #expect(throws: PageFetchError.unsupportedScheme) {
            _ = try await fetcher.fetch(URL(string: "file:///etc/passwd")!)
        }
        let pdf = HTTPPageFetcher(http: FakeHTTPClient { _ in .init(body: "%PDF", headers: ["Content-Type": "application/pdf"]) })
        await #expect(throws: PageFetchError.unsupportedContentType("application/pdf")) {
            _ = try await pdf.fetch(URL(string: "https://exemple.fr/doc.pdf")!)
        }
    }

    // MARK: Pipeline complet

    @Test func pipelineSearchesFetchesAndSummarizesWithSources() async throws {
        let urlA = URL(string: "https://a.fr/matisse")!
        let urlB = URL(string: "https://b.fr/papiers-decoupes")!
        let search = FakeSearchProvider(results: [
            SearchResult(title: "Matisse", url: urlA, snippet: "Extrait A"),
            SearchResult(title: "Papiers découpés", url: urlB, snippet: "Extrait B du moteur"),
        ])
        let pageA = String(repeating: "Matisse réalise ses papiers gouachés découpés à partir de 1943. ", count: 10)
        let fetcher = FakePageFetcher(pages: [urlA: pageA]) // B échoue → extrait du moteur
        let llm = FakeLLMProvider { _ in "Matisse découpe des papiers gouachés [1]. Voir aussi [2][7]." }

        let pipeline = ResearchPipeline(
            search: search, fetcher: fetcher, llm: llm,
            library: repositoryTemplateLibrary(), model: "gemma4:12b", maxResults: 5, maxCharactersPerPage: 300
        )

        var events: [ResearchEvent] = []
        for try await event in pipeline.run(query: "  Matisse  papiers découpés ") {
            events.append(event)
        }

        // Seule la requête nettoyée est partie vers le moteur.
        #expect(search.queries == ["Matisse papiers découpés"])
        #expect(events.first == .searching(query: "Matisse papiers découpés"))

        guard case let .completed(report) = events.last else {
            Issue.record("Pas de rapport final")
            return
        }
        #expect(report.sources.map(\.number) == [1, 2])
        #expect(report.sources[0].origin == .page)
        #expect(report.sources[0].text.count <= 300 + 4)
        if case .snippet = report.sources[1].origin {} else { Issue.record("La source 2 aurait dû utiliser l'extrait") }
        #expect(report.sources[1].text == "Extrait B du moteur")
        #expect(report.invalidCitations == [7])
        #expect(report.uncitedSources.isEmpty)
        #expect(report.markdown.contains("### Sources"))
        #expect(report.markdown.contains("1. [Matisse](https://a.fr/matisse)"))
        #expect(report.markdown.contains("2. [Papiers découpés](https://b.fr/papiers-decoupes)"))

        // Le prompt envoyé au LLM contient les sources numérotées et la requête.
        let prompt = try #require(llm.requests.first?.messages.last?.content)
        #expect(prompt.contains("[1] Matisse — https://a.fr/matisse"))
        #expect(prompt.contains("[2] Papiers découpés — https://b.fr/papiers-decoupes"))
        #expect(prompt.contains("Matisse papiers découpés"))

        let deltas = events.compactMap { event -> String? in
            if case let .summaryDelta(text) = event { return text } else { return nil }
        }
        #expect(deltas.joined() == report.summary)
    }

    @Test func pipelineRefusesLongQueriesBeforeAnyNetworkCall() async {
        let search = FakeSearchProvider(results: [])
        let pipeline = ResearchPipeline(
            search: search, fetcher: FakePageFetcher(pages: [:]), llm: FakeLLMProvider(),
            library: repositoryTemplateLibrary(), model: "m"
        )
        let seanceEntiere = String(repeating: "Consigne : réaliser un collage. ", count: 30)
        await #expect(throws: SearchError.queryTooLong(limit: SearchQueryPolicy.maxLength)) {
            for try await _ in pipeline.run(query: seanceEntiere) {}
        }
        #expect(search.queries.isEmpty)
    }

    @Test func citationParsing() {
        #expect(ResearchPipeline.citations(in: "A [1] B [2][3] C [4, 5] D [lien](https://x) E [ 6 ]") == [1, 2, 3, 4, 5, 6])
        #expect(ResearchPipeline.citations(in: "Aucune citation") == [])
    }

    @Test func truncationPrefersSentenceBoundary() {
        let text = "Première phrase assez longue. Deuxième phrase qui dépasse la limite fixée."
        let truncated = ResearchPipeline.truncate(text, to: 45)
        #expect(truncated == "Première phrase assez longue. […]")
        #expect(ResearchPipeline.truncate("court", to: 45) == "court")
    }
}
