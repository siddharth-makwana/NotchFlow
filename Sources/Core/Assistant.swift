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

    /// A Llama model if one is installed, else any model that can chat.
    public static func pickModel(_ names: [String]) -> String? {
        names.first { $0.lowercased().hasPrefix("llama") } ?? names.first { !$0.lowercased().contains("embed") }
    }
}
