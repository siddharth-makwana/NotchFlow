import Foundation

/// One spoken word of a script.
public struct ScriptWord: Equatable {
    /// UTF-16 range in the source text.
    public let range: NSRange
    /// Lowercased letters, marks and digits only; used for speech matching.
    public let normalized: String
}

/// A `[Pause]`-style marker or other bracketed stage direction. Never counted as speech.
public struct ScriptMarker: Equatable {
    public let range: NSRange
    /// Seconds to hold. Zero for a plain stage direction.
    public let pause: Double
    /// Index of the first word that follows the marker.
    public let wordIndex: Int
}

public struct PauseDurations: Equatable {
    public var short: Double
    public var normal: Double
    public var long: Double
    public init(short: Double = 1, normal: Double = 2, long: Double = 4) {
        self.short = short; self.normal = normal; self.long = long
    }
}

public struct ScriptDocument: Equatable {
    public let text: String
    public let words: [ScriptWord]
    public let markers: [ScriptMarker]

    public var wordCount: Int { words.count }

    /// Total hold time before each word index.
    public var pauses: [Int: Double] {
        markers.reduce(into: [:]) { if $1.pause > 0 { $0[$1.wordIndex, default: 0] += $1.pause } }
    }

    public func duration(wpm: Double) -> Double {
        guard wpm > 0 else { return 0 }
        return Double(wordCount) / wpm * 60 + pauses.values.reduce(0, +)
    }

    public func remaining(from progress: Double, wpm: Double) -> Double {
        guard wpm > 0 else { return 0 }
        let words = max(0, Double(wordCount) - progress)
        let held = pauses.filter { Double($0.key) > progress }.values.reduce(0, +)
        return words / wpm * 60 + held
    }

    public static func normalize(_ raw: Substring) -> String {
        var out = String.UnicodeScalarView()
        for scalar in String(raw).precomposedStringWithCanonicalMapping.lowercased().unicodeScalars
        where CharacterSet.alphanumerics.contains(scalar) {
            out.append(scalar)
        }
        return String(out)
    }

    static func pauseSeconds(for body: String, durations: PauseDurations) -> Double {
        let key = body.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        switch key {
        case "pause", "रुकें": return durations.normal
        case "short pause": return durations.short
        case "long pause": return durations.long
        default:
            // [Pause 5] or [Pause 2.5s]
            guard key.hasPrefix("pause ") else { return 0 }
            var number = key.dropFirst(6)
            if number.hasSuffix("s") { number = number.dropLast() }
            guard let value = Double(number), value > 0 else { return 0 }
            return min(value, 60)
        }
    }

    public static func parse(_ text: String, durations: PauseDurations = .init()) -> ScriptDocument {
        var words: [ScriptWord] = []
        var markers: [ScriptMarker] = []
        var index = text.startIndex

        while index < text.endIndex {
            let ch = text[index]
            if ch.isWhitespace { index = text.index(after: index); continue }

            if ch == "[" {
                // A marker must close on the same line.
                var end = text.index(after: index)
                while end < text.endIndex, text[end] != "]", text[end] != "[", !text[end].isNewline {
                    end = text.index(after: end)
                }
                if end < text.endIndex, text[end] == "]" {
                    let body = String(text[text.index(after: index)..<end])
                    let range = NSRange(index...end, in: text)
                    markers.append(ScriptMarker(range: range,
                                                pause: pauseSeconds(for: body, durations: durations),
                                                wordIndex: words.count))
                    index = text.index(after: end)
                    continue
                }
            }

            var end = text.index(after: index)
            while end < text.endIndex, !text[end].isWhitespace, text[end] != "[" {
                end = text.index(after: end)
            }
            let normalized = normalize(text[index..<end])
            if !normalized.isEmpty {
                words.append(ScriptWord(range: NSRange(index..<end, in: text), normalized: normalized))
            }
            index = end
        }
        return ScriptDocument(text: text, words: words, markers: markers)
    }
}

public enum TimeText {
    public static func format(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

public enum MarkdownStripper {
    /// Removes common Markdown syntax so it is not read aloud. Pause markers survive.
    public static func plainText(_ markdown: String) -> String {
        var text = markdown
        let rules: [(String, String)] = [
            (#"(?m)^\s*(```|~~~).*$\n?"#, ""),
            (#"!\[([^\]]*)\]\([^)]*\)"#, "$1"),
            (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
            (#"(?m)^ {0,3}#{1,6}[ \t]+"#, ""),
            (#"(?m)^ {0,3}>[ \t]?"#, ""),
            (#"(?m)^([ \t]*)[-*+][ \t]+"#, "$1"),
            (#"(?m)^ {0,3}([-*_])([ \t]*\1){2,}[ \t]*$"#, ""),
            (#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#, "$2"),
            (#"(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])"#, "$1"),
            (#"(?<![\w_])_(?=\S)([^_\n]+?)(?<=\S)_(?![\w_])"#, "$1"),
            (#"`([^`\n]*)`"#, "$1"),
        ]
        for (pattern, template) in rules {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                  withTemplate: template)
        }
        return text
    }
}
