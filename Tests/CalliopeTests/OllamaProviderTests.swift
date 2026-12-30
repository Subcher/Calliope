import Foundation
import CalliopeCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import LLMService

@Suite("Fournisseur Ollama")
struct OllamaProviderTests {
    let request = LLMRequest(model: "gemma4:12b", messages: [.system("S"), .user("U")], temperature: 0.3, contextLength: 4096)

    @Test func streamsContentChunksInOrder() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: """
            {"model":"gemma4:12b","message":{"role":"assistant","content":"Bon"},"done":false}
            {"model":"gemma4:12b","message":{"role":"assistant","content":"jour"},"done":false}

            {"model":"gemma4:12b","message":{"role":"assistant","content":" !"},"done":false}
            {"model":"gemma4:12b","message":{"role":"assistant","content":""},"done":true,"eval_count":3}
            """, headers: ["Content-Type": "application/x-ndjson"])
        }
        let provider = OllamaProvider(baseURL: URL(string: "http://localhost:11434")!, http: http)

        var chunks: [String] = []
        for try await chunk in provider.streamCompletion(request) {
            chunks.append(chunk)
        }
        #expect(chunks == ["Bon", "jour", " !"])

        let sent = try #require(http.recordedRequests.first)
        #expect(sent.url?.absoluteString == "http://localhost:11434/api/chat")
        #expect(sent.httpMethod == "POST")
        let bodyData = try #require(sent.httpBody)
        let body = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        #expect(body?["model"] as? String == "gemma4:12b")
        #expect(body?["stream"] as? Bool == true)
        #expect(body?["keep_alive"] as? String == "10m")
        let options = body?["options"] as? [String: Any]
        #expect(options?["temperature"] as? Double == 0.3)
        #expect(options?["num_ctx"] as? Int == 4096)
        #expect(body?["think"] == nil, "sans réglage, le défaut du modèle s'applique")
        let messages = body?["messages"] as? [[String: String]]
        #expect(messages?.map { $0["role"] ?? "" } == ["system", "user"])
    }

    @Test func missingModelGivesActionableError() async {
        let http = FakeHTTPClient { _ in .init(status: 404, body: #"{"error":"model 'gemma4:12b' not found"}"#) }
        let provider = OllamaProvider(http: http)
        await #expect(throws: LLMError.modelNotFound("gemma4:12b")) {
            for try await _ in provider.streamCompletion(request) {}
        }
    }

    @Test func errorInsideStreamIsSurfaced() async {
        let http = FakeHTTPClient { _ in .init(body: #"{"error":"out of memory"}"#) }
        let provider = OllamaProvider(http: http)
        await #expect(throws: LLMError.provider("out of memory")) {
            for try await _ in provider.streamCompletion(request) {}
        }
    }

    @Test func invalidLineIsReported() {
        #expect(throws: LLMError.self) {
            try OllamaProvider.parseChunk("pas du json", model: "m")
        }
        let blank = try? OllamaProvider.parseChunk("   ", model: "m")
        #expect(blank?.text == "" && blank?.done == false)
    }

    @Test func listsInstalledModels() async throws {
        let http = FakeHTTPClient { request in
            #expect(request.url?.path == "/api/tags")
            return .init(body: #"{"models":[{"name":"mistral-small3.2:24b","size":15000000000},{"name":"gemma4:12b","size":8000000000}]}"#)
        }
        let models = try await OllamaProvider(http: http).availableModels()
        #expect(models.map(\.name) == ["gemma4:12b", "mistral-small3.2:24b"])
        #expect(models.first?.sizeBytes == 8_000_000_000)
    }

    @Test func completeConcatenatesChunks() async throws {
        let llm = FakeLLMProvider { _ in "Une réponse assez longue pour plusieurs fragments." }
        let text = try await llm.complete(request)
        #expect(text == "Une réponse assez longue pour plusieurs fragments.")
    }

    @Test func finalLineCarriesStatistics() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: """
            {"message":{"content":"Salut"},"done":false}
            {"message":{"content":""},"done":true,"total_duration":3000000000,"load_duration":1000000000,"prompt_eval_count":50,"prompt_eval_duration":500000000,"eval_count":40,"eval_duration":2000000000}
            """)
        }
        var events: [OllamaStreamEvent] = []
        for try await event in OllamaProvider(http: http).streamEvents(request) {
            events.append(event)
        }
        #expect(events.count == 2)
        guard case let .finished(stats) = events.last else {
            Issue.record("Statistiques absentes")
            return
        }
        #expect(stats.outputTokensPerSecond == 20)
        #expect(stats.promptTokensPerSecond == 100)
        #expect(stats.loadDuration == 1)
    }

    @Test func tokenLimitIsSentAndReported() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: """
            {"message":{"content":"Début"},"done":false}
            {"message":{"content":""},"done":true,"done_reason":"length","eval_count":5,"eval_duration":1000000000}
            """)
        }
        let limited = LLMRequest(model: "gemma4:12b", messages: [.user("U")], maxOutputTokens: 5, thinking: false)
        var events: [OllamaStreamEvent] = []
        for try await event in OllamaProvider(http: http).streamEvents(limited) {
            events.append(event)
        }
        let sent = try #require(http.recordedRequests.first?.httpBody)
        let body = try JSONSerialization.jsonObject(with: sent) as? [String: Any]
        let options = body?["options"] as? [String: Any]
        #expect(options?["num_predict"] as? Int == 5)
        #expect(body?["think"] as? Bool == false)
        guard case let .finished(stats) = events.last else {
            Issue.record("Statistiques absentes")
            return
        }
        #expect(stats.stoppedAtTokenLimit)
    }

    @Test func thinkingIsSeparatedFromAnswer() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: """
            {"message":{"content":"","thinking":"Je réfléchis."},"done":false}
            {"message":{"content":"Réponse"},"done":false}
            {"message":{"content":""},"done":true,"done_reason":"stop"}
            """)
        }
        var events: [OllamaStreamEvent] = []
        for try await event in OllamaProvider(http: http).streamEvents(request) {
            events.append(event)
        }
        #expect(events.prefix(2) == [.thinking("Je réfléchis."), .text("Réponse")])
        guard case let .finished(stats) = events.last else {
            Issue.record("Statistiques absentes")
            return
        }
        #expect(!stats.stoppedAtTokenLimit)

        // La réflexion n'apparaît jamais dans le texte inséré dans la séance.
        var chunks: [String] = []
        for try await chunk in OllamaProvider(http: http).streamCompletion(request) {
            chunks.append(chunk)
        }
        #expect(chunks == ["Réponse"])
    }

    @Test func loadedModelsReportMemory() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: #"{"models":[{"name":"gemma4:12b","size":9000000000,"size_vram":9000000000}]}"#)
        }
        let loaded = try await OllamaProvider(http: http).loadedModels()
        #expect(loaded == [OllamaLoadedModel(name: "gemma4:12b", sizeBytes: 9_000_000_000, gpuBytes: 9_000_000_000)])
    }
}

@Suite("Installation et mise à jour")
struct SetupTests {
    @Test func releaseFromGitHub() throws {
        func json(_ tag: String, _ asset: String, _ url: String) -> Data {
            Data(#"{"tag_name":"\#(tag)","body":"- Notes","html_url":"https://github.com/a/b","assets":[{"name":"\#(asset)","browser_download_url":"\#(url)"}]}"#.utf8)
        }
        let release = try AppRelease.parse(json("v1.0.123", "Calliope.zip", "https://github.com/a/b/Calliope.zip"))
        #expect(release?.build == 123)
        #expect(release?.version == "1.0.123")
        #expect(try AppRelease.parse(json("v1.0.123", "Autre.zip", "https://github.com/a/b/Autre.zip")) == nil)
        #expect(try AppRelease.parse(json("v1.0.123", "Calliope.zip", "https://ailleurs.example/Calliope.zip")) == nil)
        #expect(try AppRelease.parse(json("beta", "Calliope.zip", "https://github.com/a/b/Calliope.zip")) == nil)
    }

    @Test func pullAddsUpEveryFile() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: """
            {"status":"pulling manifest"}
            {"status":"pulling a","digest":"a","total":100,"completed":40}
            {"status":"pulling a","digest":"a","total":100,"completed":100}
            {"status":"pulling b","digest":"b","total":50,"completed":50}
            {"status":"verifying sha256 digest"}
            {"status":"success"}
            """)
        }
        var updates: [OllamaPullProgress] = []
        for try await update in OllamaProvider().pull("gemma4:12b", http: http) { updates.append(update) }
        #expect(updates[1] == OllamaPullProgress(completed: 40, total: 100, isVerifying: false))
        #expect(updates[4] == OllamaPullProgress(completed: 150, total: 150, isVerifying: true))
        let sent = try #require(http.recordedRequests.first)
        #expect(sent.url?.path == "/api/pull")
        #expect(String(decoding: sent.httpBody ?? Data(), as: UTF8.self) == #"{"model":"gemma4:12b"}"#)
    }

    @Test func interruptedOrRefusedPullFails() async {
        for body in [#"{"status":"pulling a","digest":"a","total":100,"completed":40}"#, #"{"error":"no space left"}"#] {
            let http = FakeHTTPClient { _ in .init(body: body) }
            await #expect(throws: LLMError.self) {
                for try await _ in OllamaProvider().pull("m", http: http) {}
            }
        }
    }

    @Test func modelSizeIsKnownBeforeDownloading() async {
        #expect(OllamaModelSize.manifestURL(for: "gemma4:12b")?.absoluteString == "https://registry.ollama.ai/v2/library/gemma4/manifests/12b")
        #expect(OllamaModelSize.manifestURL(for: "moi/modele")?.absoluteString == "https://registry.ollama.ai/v2/moi/modele/manifests/latest")
        let found = FakeHTTPClient { _ in .init(body: #"{"layers":[{"size":7000},{"size":500}]}"#) }
        #expect(await OllamaModelSize.fetch("gemma4:12b", http: found) == 7500)
        let broken = FakeHTTPClient { _ in .init(body: "?") }
        #expect(await OllamaModelSize.fetch("gemma4:12b", http: broken) == 7_600_000_000)
        #expect(await OllamaModelSize.fetch("inconnu", http: broken) == nil)
    }
}
