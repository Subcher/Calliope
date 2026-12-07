import Foundation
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
}
