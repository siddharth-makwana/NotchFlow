import Foundation

/// Tracks where the reader is in a script, given a (possibly noisy) live transcript.
public struct SpeechAligner {
    private let script: [String]
    /// Index of the next word the reader is expected to say.
    public private(set) var position: Int = 0

    public init(words: [String], position: Int = 0) {
        script = words
        self.position = min(max(0, position), words.count)
    }

    public mutating func reset(to newPosition: Int) {
        position = min(max(0, newPosition), script.count)
    }

    public static func words(in transcript: String) -> [String] {
        transcript.split(whereSeparator: \.isWhitespace)
            .map { ScriptDocument.normalize($0) }
            .filter { !$0.isEmpty }
    }

    static func similar(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        let longest = max(x.count, y.count)
        if longest < 4 || abs(x.count - y.count) > 2 { return 0 }
        var previous = Array(0...y.count)
        var current = previous
        for i in 1...max(1, x.count) where !x.isEmpty {
            current[0] = i
            for j in 1...max(1, y.count) where !y.isEmpty {
                current[j] = min(previous[j] + 1, current[j - 1] + 1,
                                 previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        let score = 1 - Double(previous[y.count]) / Double(longest)
        return score >= 0.7 ? score * 0.8 : 0
    }

    /// Best alignment of `heard` ending exactly at script index `end`.
    private func score(_ heard: [String], endingAt end: Int) -> (score: Double, matches: Int) {
        var total = 0.0, matches = 0
        var s = end, h = heard.count - 1
        while h >= 0, s >= 0 {
            let direct = Self.similar(heard[h], script[s])
            if direct > 0 {
                total += direct; matches += 1; s -= 1; h -= 1
            } else if s > 0, Self.similar(heard[h], script[s - 1]) > 0 {
                total -= 0.4; s -= 1          // reader skipped, or recogniser dropped, a word
            } else {
                total -= 0.35; h -= 1         // extra or misheard word
            }
            if total < -1 { break }
        }
        return (total, matches)
    }

    /// Feed the latest words of the transcript. Returns the new position, or nil to stay put.
    @discardableResult
    public mutating func update(heard allHeard: [String]) -> Int? {
        let heard = Array(allHeard.suffix(7))
        guard let last = heard.last, !script.isEmpty else { return nil }

        var best: (end: Int, value: Double)?
        let lower = max(0, position - 8), upper = min(script.count - 1, position + 30)
        if lower <= upper {
            for end in lower...upper where Self.similar(last, script[end]) > 0 {
                let result = score(heard, endingAt: end)
                let step = end + 1 - position
                // One matching word is only trusted if it is the very next word or close to it.
                let trusted = result.matches >= 2 && result.score >= 1.4
                    || (step >= 1 && step <= 2 && result.score > 0.6)
                if !trusted { continue }
                if step < 0 && (result.matches < 4 || result.score < 3.2) { continue }
                if step > 8 && (result.matches < 3 || result.score < 2.4) { continue }
                let value = result.score - Double(abs(step - 1)) * (step < 1 ? 0.12 : 0.05)
                if best == nil || value > best!.value { best = (end, value) }
            }
        }

        // Nothing nearby: the reader may have jumped. Demand a long, unambiguous match.
        if best == nil, heard.count >= 5 {
            var candidates: [(Int, Double)] = []
            for end in script.indices where Self.similar(last, script[end]) > 0 {
                let result = score(heard, endingAt: end)
                if result.matches >= 5, result.score >= 4.2 { candidates.append((end, result.score)) }
            }
            candidates.sort { $0.1 > $1.1 }
            if let top = candidates.first, candidates.count == 1 || top.1 - candidates[1].1 > 0.5 {
                best = (top.0, top.1)
            }
        }

        guard let found = best, found.end + 1 != position else { return nil }
        position = found.end + 1
        return position
    }
}
