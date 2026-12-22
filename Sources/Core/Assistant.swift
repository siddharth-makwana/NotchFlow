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

    /// A Llama model if one is installed, else any model that can chat.
    public static func pickModel(_ names: [String]) -> String? {
        names.first { $0.lowercased().hasPrefix("llama") } ?? names.first { !$0.lowercased().contains("embed") }
    }
}
