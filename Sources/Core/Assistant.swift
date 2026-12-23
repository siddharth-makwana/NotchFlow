import Foundation

/// The rules of the listening assistant that do not depend on audio or the network.
public enum AssistantText {
    /// Short fragments ("okay", "thank you") are not worth an answer.
    public static func worthAnswering(_ text: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace).count >= 4
    }

    /// The model is told to reply SKIP when nothing needs an answer.
    /// While streaming, hold back anything that may still turn out to be that word.
    public static func display(_ draft: String) -> String? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = text.uppercased()
        if text.isEmpty || "SKIP".hasPrefix(upper) || upper.hasPrefix("SKIP") { return nil }
        return text
    }

    /// One line of Ollama's streamed `/api/chat` reply.
    public static func token(fromLine line: String) -> (text: String, done: Bool)? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return nil }
        let text = (object["message"] as? [String: Any])?["content"] as? String ?? ""
        return (text, object["done"] as? Bool ?? false)
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }

    /// With speakers on, the microphone also picks up the other side. That is not you talking.
    public static func isEcho(_ mine: String, of theirs: String) -> Bool {
        let said = words(mine), heard = Set(words(theirs))
        guard !said.isEmpty else { return false }
        return said.filter(heard.contains).count * 10 >= said.count * 6
    }

    public static func isQuestion(_ text: String) -> Bool {
        if text.trimmingCharacters(in: .whitespaces).hasSuffix("?") { return true }
        // People rarely start cleanly: "so, what is…", "hey, can you…".
        let fillers: Set = ["so", "ok", "okay", "hey", "um", "uh", "well", "and", "now", "please", "hi", "hello"]
        let said = words(text).drop { fillers.contains($0) }
        let asking: Set = ["what", "what's", "why", "how", "when", "where", "who", "which", "explain", "tell"]
        let openers: Set = ["can", "could", "would", "should", "is", "are", "do", "does", "did", "will", "give", "define",
                            "write", "show", "help", "suggest"]
        return said.prefix(3).contains(where: asking.contains) || said.first.map(openers.contains) ?? false
    }

    /// Questions are answered. When nobody else has been talking, you are talking to the assistant,
    /// so anything more than a word or two is.
    public static func answersMe(_ text: String, othersTalking: Bool) -> Bool {
        let count = words(text).count
        if isQuestion(text) { return count >= 2 }
        return !othersTalking && count >= 4
    }

    /// The model you chose if it is still installed; else a Llama model, else any model that can chat.
    public static func pickModel(_ names: [String], preferred: String = "") -> String? {
        if names.contains(preferred) { return preferred }
        return names.first { $0.lowercased().hasPrefix("llama") } ?? names.first { !$0.lowercased().contains("embed") }
    }
}

/// Where suggested answers come from. Only `local` keeps the words heard on this Mac.
public enum AssistantProvider: String, Codable, CaseIterable, Identifiable {
    case local, claude, other
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .local: return "On this Mac (Ollama)"
        case .claude: return "Claude"
        case .other: return "Other (OpenAI-compatible)"
        }
    }
}

/// The model that answers and, for a cloud one, the address it is reached at.
public struct AssistantBackend: Equatable {
    public var provider: AssistantProvider
    public var model: String
    public var address: String
    public init(provider: AssistantProvider = .local, model: String = "", address: String = "") {
        self.provider = provider; self.model = model; self.address = address
    }
}

/// Requests to a cloud model and its streamed reply, for Claude's Messages API and for the
/// chat-completions format that OpenAI and many other providers accept.
public enum CloudChat {
    public static let claudeAddress = "https://api.anthropic.com/v1"
    public static let defaultClaudeModel = "claude-opus-5-6"
    public static let defaultOtherAddress = "https://api.openai.com/v1"

    public enum Event: Equatable {
        case text(String), done
        /// The provider's safety checks refused to answer.
        case declined
        case failed(String)
    }

    /// The key travels with every request, so only https is accepted, or a server on this Mac.
    public static func endpoint(_ backend: AssistantBackend) -> URL? {
        var base = backend.address.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        // An address copied from a provider's examples often ends at one of its pages; the part before it is wanted.
        for page in ["/chat/completions", "/models", "/messages"] where base.lowercased().hasSuffix(page) {
            base.removeLast(page.count)
        }
        while base.hasSuffix("/") { base.removeLast() }
        guard backend.provider != .local, let url = URL(string: base), let host = url.host, !host.isEmpty,
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1"].contains(host)) else { return nil }
        return url.appendingPathComponent(backend.provider == .claude ? "messages" : "chat/completions")
    }

    /// Claude models that can pass a refused request on to another Claude model.
    static let reroutes: Set = ["claude-opus-5-6", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-6",
                                "claude-sonnet-5-5", "claude-fable-5-2", "claude-fable-5-1"]

    /// `turns` are the earlier questions and answers, then the new line, as role and content.
    public static func request(_ backend: AssistantBackend, key: String, system: String,
                               turns: [[String: String]]) -> URLRequest? {
        guard let url = endpoint(backend) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["model": backend.model, "stream": true]
        if backend.provider == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            body["system"] = system
            body["messages"] = turns
            // An answer is three short sentences; the rest is room for the model to think first.
            body["max_tokens"] = 2048
            // The answer is wanted while the conversation is still going.
            body["output_config"] = ["effort": "low"]
            if reroutes.contains(backend.model) {
                request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
                body["fallbacks"] = "default"
            }
        } else {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            body["messages"] = [["role": "system", "content": system]] + turns
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// One line of the streamed reply. Lines that carry no words, such as the model's thinking, give nil.
    public static func event(fromLine line: String, from provider: AssistantProvider) -> Event? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard let object = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { return nil }
        if let error = object["error"] as? [String: Any] {
            return .failed(error["message"] as? String ?? "The model did not answer.")
        }
        guard provider == .claude else {
            let delta = (object["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any]
            guard let text = delta?["content"] as? String, !text.isEmpty else { return nil }
            return .text(text)
        }
        let delta = object["delta"] as? [String: Any]
        switch object["type"] as? String {
        case "content_block_delta":
            guard delta?["type"] as? String == "text_delta", let text = delta?["text"] as? String else { return nil }
            return .text(text)
        case "message_delta": return delta?["stop_reason"] as? String == "refusal" ? .declined : nil
        case "message_stop": return .done
        default: return nil
        }
    }

    /// What to show when the provider answers with an error instead of a reply.
    public static func problem(status: Int, body: Data) -> String {
        if status == 401 || status == 403 { return "The API key was not accepted. Replace it in Dashboard Settings." }
        let root = try? JSONSerialization.jsonObject(with: body)
        // Some providers wrap the error in a list.
        let object = root as? [String: Any] ?? (root as? [[String: Any]])?.first
        if let message = (object?["error"] as? [String: Any])?["message"] as? String, !message.isEmpty {
            return String(message.prefix(240))
        }
        // A page that is not the provider's API answers like this.
        if status == 404 { return "Nothing answers at that address. Check the address and the model name in Dashboard Settings." }
        return "The model did not answer (error \(status))."
    }
}
