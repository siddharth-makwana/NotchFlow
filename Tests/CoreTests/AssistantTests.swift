import XCTest
@testable import NotchFlowCore

final class AssistantTests: XCTestCase {
    func testOnlyRealSentencesAreAnswered() {
        XCTAssertFalse(AssistantText.worthAnswering("okay thank you"))
        XCTAssertTrue(AssistantText.worthAnswering("what is your experience"))
    }

    func testSkipIsNeverShown() {
        for draft in ["", "S", "SK", "SKIP", "skip.", " SKIP\n"] { XCTAssertNil(AssistantText.display(draft), draft) }
        XCTAssertEqual(AssistantText.display(" Sure, I can. "), "Sure, I can.")
    }

    func testStreamLines() {
        let token = AssistantText.token(fromLine: #"{"message":{"role":"assistant","content":"Hi"},"done":false}"#)
        XCTAssertEqual(token?.text, "Hi")
        XCTAssertEqual(token?.done, false)
        XCTAssertEqual(AssistantText.token(fromLine: #"{"done":true}"#)?.done, true)
        XCTAssertNil(AssistantText.token(fromLine: "not json"))
    }

    func testSpeakerEchoIsNotYou() {
        XCTAssertTrue(AssistantText.isEcho("tell me about your last project", of: "So, tell me about your last project."))
        XCTAssertFalse(AssistantText.isEcho("how do I answer that well", of: "Tell me about your last project."))
        XCTAssertFalse(AssistantText.isEcho("hello", of: ""))
    }

    func testYourQuestionsAreRecognised() {
        XCTAssertTrue(AssistantText.isQuestion("what is a binary tree"))
        XCTAssertTrue(AssistantText.isQuestion("you mean the second one?"))
        XCTAssertFalse(AssistantText.isQuestion("I worked there for two years."))
    }

    func testShortAndCasualQuestionsAreAnswered() {
        XCTAssertTrue(AssistantText.answersMe("What is Python", othersTalking: true))
        XCTAssertTrue(AssistantText.answersMe("So, can you explain closures", othersTalking: true))
        XCTAssertTrue(AssistantText.answersMe("I need an idea for dinner", othersTalking: false))
        XCTAssertFalse(AssistantText.answersMe("I worked there for two years", othersTalking: true))
        XCTAssertFalse(AssistantText.answersMe("okay", othersTalking: false))
    }

    func testModelChoice() {
        XCTAssertEqual(AssistantText.pickModel(["qwen2.5:latest", "llama3.2:latest"]), "llama3.2:latest")
        XCTAssertEqual(AssistantText.pickModel(["nomic-embed-text", "qwen2.5"]), "qwen2.5")
        XCTAssertNil(AssistantText.pickModel(["nomic-embed-text"]))
        XCTAssertEqual(AssistantText.pickModel(["qwen2.5:latest", "llama3.2:latest"], preferred: "qwen2.5:latest"), "qwen2.5:latest")
        // A model that has since been removed from Ollama is not asked for.
        XCTAssertEqual(AssistantText.pickModel(["qwen2.5:latest", "llama3.2:latest"], preferred: "gone:latest"), "llama3.2:latest")
    }

    private func body(_ request: URLRequest?) -> [String: Any] {
        (request?.httpBody).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    func testClaudeRequest() {
        let backend = AssistantBackend(provider: .claude, model: "claude-opus-5-6", address: CloudChat.claudeAddress)
        let request = CloudChat.request(backend, key: "secret", system: "Be brief.", turns: [["role": "user", "content": "Hi"]])
        XCTAssertEqual(request?.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request?.httpMethod, "POST")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "x-api-key"), "secret")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertNil(request?.value(forHTTPHeaderField: "Authorization"))
        let sent = body(request)
        XCTAssertEqual(sent["model"] as? String, "claude-opus-5-6")
        XCTAssertEqual(sent["system"] as? String, "Be brief.")
        XCTAssertEqual(sent["stream"] as? Bool, true)
        XCTAssertNotNil(sent["max_tokens"] as? Int)
        XCTAssertEqual(sent["messages"] as? [[String: String]], [["role": "user", "content": "Hi"]])
        XCTAssertEqual(sent["fallbacks"] as? String, "default")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "anthropic-beta"), "server-side-fallback-2026-07-01")
    }

    func testOnlyModelsThatCanRerouteAskForIt() {
        let backend = AssistantBackend(provider: .claude, model: "claude-haiku-5-5", address: CloudChat.claudeAddress)
        let request = CloudChat.request(backend, key: "secret", system: "", turns: [])
        XCTAssertNil(body(request)["fallbacks"])
        XCTAssertNil(request?.value(forHTTPHeaderField: "anthropic-beta"))
    }

    func testOpenAICompatibleRequest() {
        let backend = AssistantBackend(provider: .other, model: "some-model", address: " https://example.com/v1/ ")
        let request = CloudChat.request(backend, key: "secret", system: "Be brief.", turns: [["role": "user", "content": "Hi"]])
        XCTAssertEqual(request?.url?.absoluteString, "https://example.com/v1/chat/completions")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertNil(request?.value(forHTTPHeaderField: "x-api-key"))
        let sent = body(request)
        XCTAssertEqual(sent["messages"] as? [[String: String]],
                       [["role": "system", "content": "Be brief."], ["role": "user", "content": "Hi"]])
        XCTAssertNil(sent["system"])
    }

    func testAnAddressPastedWithItsLastPageStillWorks() {
        func url(_ address: String, _ provider: AssistantProvider = .other) -> String? {
            CloudChat.endpoint(AssistantBackend(provider: provider, model: "m", address: address))?.absoluteString
        }
        let groq = "https://api.groq.com/openai/v1/chat/completions"
        XCTAssertEqual(url("https://api.groq.com/openai/v1"), groq)
        XCTAssertEqual(url("https://api.groq.com/openai/v1/models"), groq)
        XCTAssertEqual(url("https://api.groq.com/openai/v1/chat/completions/"), groq)
        XCTAssertEqual(url("https://api.anthropic.com/v1/messages", .claude), "https://api.anthropic.com/v1/messages")
    }

    func testTheKeyIsOnlySentOverHTTPSOrToThisMac() {
        func ok(_ address: String) -> Bool {
            CloudChat.endpoint(AssistantBackend(provider: .other, model: "m", address: address)) != nil
        }
        XCTAssertTrue(ok("https://api.example.com/v1"))
        XCTAssertTrue(ok("http://localhost:1234/v1"))
        XCTAssertTrue(ok("http://127.0.0.1:1234/v1"))
        XCTAssertFalse(ok("http://api.example.com/v1"))
        XCTAssertFalse(ok("api.example.com/v1"))
        XCTAssertFalse(ok(""))
        XCTAssertNil(CloudChat.endpoint(AssistantBackend(provider: .local, model: "m", address: "https://example.com")))
    }

    func testClaudeStream() {
        func event(_ line: String) -> CloudChat.Event? { CloudChat.event(fromLine: line, from: .claude) }
        XCTAssertEqual(event(#"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hi"}}"#), .text("Hi"))
        XCTAssertNil(event(#"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Hm"}}"#))
        XCTAssertNil(event("event: content_block_delta"))
        XCTAssertNil(event(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#))
        XCTAssertEqual(event(#"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#), .declined)
        XCTAssertEqual(event(#"data: {"type":"message_stop"}"#), .done)
        XCTAssertEqual(event(#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#), .failed("Overloaded"))
    }

    func testOpenAICompatibleStream() {
        func event(_ line: String) -> CloudChat.Event? { CloudChat.event(fromLine: line, from: .other) }
        XCTAssertEqual(event(#"data: {"choices":[{"index":0,"delta":{"content":"Hi"}}]}"#), .text("Hi"))
        XCTAssertEqual(event(#"data:{"choices":[{"index":0,"delta":{"content":"Hi"}}]}"#), .text("Hi"))
        XCTAssertNil(event(#"data: {"choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}"#))
        XCTAssertNil(event(#"data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#))
        XCTAssertNil(event(#"data: {"choices":[],"usage":{"total_tokens":9}}"#))
        XCTAssertEqual(event("data: [DONE]"), .done)
        XCTAssertNil(event(": keep-alive"))
    }

    func testProviderErrorsAreExplained() {
        XCTAssertTrue(CloudChat.problem(status: 401, body: Data()).contains("API key"))
        let claude = Data(#"{"type":"error","error":{"type":"not_found_error","message":"model: nope"}}"#.utf8)
        XCTAssertEqual(CloudChat.problem(status: 404, body: claude), "model: nope")
        let listed = Data(#"[{"error":{"code":429,"message":"Quota exceeded"}}]"#.utf8)
        XCTAssertEqual(CloudChat.problem(status: 429, body: listed), "Quota exceeded")
        XCTAssertEqual(CloudChat.problem(status: 500, body: Data("oops".utf8)), "The model did not answer (error 500).")
        // A website instead of an API: a 404 page with no explanation in it.
        XCTAssertTrue(CloudChat.problem(status: 404, body: Data("<html>Not found</html>".utf8)).contains("address"))
    }
}
