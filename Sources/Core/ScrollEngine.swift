import Foundation

/// Playback position measured in words (fractional), independent of layout.
public struct ScrollEngine: Equatable {
    public private(set) var progress: Double = 0
    public private(set) var pauseRemaining: Double = 0
    public private(set) var wordCount: Int = 0
    private var pauses: [Int: Double] = [:]
    private var consumed: Set<Int> = []

    public init() {}

    public var isFinished: Bool { wordCount > 0 && progress >= Double(wordCount) }

    public mutating func load(wordCount: Int, pauses: [Int: Double], at position: Double = 0) {
        self.wordCount = wordCount
        self.pauses = pauses
        seek(to: position)
    }

    public mutating func seek(to position: Double) {
        progress = min(max(0, position), Double(wordCount))
        pauseRemaining = 0
        // Markers at or before the new position do not fire again; later ones are re-armed.
        consumed = Set(pauses.keys.filter { Double($0) <= progress && $0 != 0 })
        if progress > 0 { consumed.insert(0) }
    }

    /// Continuous scrolling at `wpm`, holding at pause markers.
    public mutating func advance(by dt: Double, wpm: Double) {
        var time = max(0, dt)
        let rate = max(0, wpm) / 60
        while time > 0 {
            if pauseRemaining > 0 {
                let used = min(time, pauseRemaining)
                pauseRemaining -= used
                time -= used
                continue
            }
            let here = Int(progress.rounded(.down))
            if Double(here) == progress, let hold = pauses[here], !consumed.contains(here) {
                consumed.insert(here)
                pauseRemaining = hold
                continue
            }
            guard rate > 0, progress < Double(wordCount) else { return }
            let boundary = Double(here + 1)
            let needed = (boundary - progress) / rate
            if needed <= time {
                progress = min(boundary, Double(wordCount))
                time -= needed
            } else {
                progress += rate * time
                time = 0
            }
        }
    }

    /// Eases toward a position reported by speech following.
    public mutating func approach(_ target: Double, dt: Double, response: Double = 5) {
        let goal = min(max(0, target), Double(wordCount))
        let delta = goal - progress
        if abs(delta) < 0.01 { progress = goal; return }
        progress += delta * min(1, max(0, dt) * response)
    }
}

/// Maps playback position to a vertical offset in laid-out text and back.
public struct LineMap: Equatable {
    public struct Line: Equatable {
        public let firstWord: Int
        public let top: Double
        public let height: Double
        public init(firstWord: Int, top: Double, height: Double) {
            self.firstWord = firstWord; self.top = top; self.height = height
        }
    }

    /// Only lines containing words, in order.
    public let lines: [Line]
    public let wordCount: Int

    public init(lines: [Line], wordCount: Int) {
        self.lines = lines
        self.wordCount = wordCount
    }

    public func lineIndex(forProgress progress: Double) -> Int {
        var low = 0, high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if Double(lines[mid].firstWord) <= progress { low = mid } else { high = mid - 1 }
        }
        return max(0, low)
    }

    private func span(_ i: Int) -> (words: Double, y0: Double, y1: Double) {
        let line = lines[i]
        let nextWord = i + 1 < lines.count ? lines[i + 1].firstWord : wordCount
        let nextTop = i + 1 < lines.count ? lines[i + 1].top : line.top + line.height
        return (Double(max(1, nextWord - line.firstWord)), line.top, nextTop)
    }

    public func offset(forProgress progress: Double) -> Double {
        guard !lines.isEmpty else { return 0 }
        let i = lineIndex(forProgress: progress)
        let s = span(i)
        let t = min(1, max(0, (progress - Double(lines[i].firstWord)) / s.words))
        return s.y0 + t * (s.y1 - s.y0)
    }

    /// Where the text should sit so the line being read stays fully visible. While a line is
    /// read it rises by at most one line height, from the slot below the reading line into it.
    /// Larger gaps (paragraphs, markers) are left to the caller's easing.
    public func scrollTarget(forProgress progress: Double, lineHeight: Double, linesAbove: Int) -> (offset: Double, focus: Double) {
        guard !lines.isEmpty else { return (0, 0) }
        let i = lineIndex(forProgress: progress)
        let s = span(i)
        let t = min(1, max(0, (progress - Double(lines[i].firstWord)) / s.words))
        let travelled = s.y0 + t * min(s.y1 - s.y0, lineHeight)
        return (max(0, travelled - Double(linesAbove + 1) * lineHeight), s.y0)
    }

    public func progress(forOffset offset: Double) -> Double {
        guard let first = lines.first else { return 0 }
        if offset <= first.top { return 0 }
        var i = 0
        while i + 1 < lines.count, lines[i + 1].top <= offset { i += 1 }
        let s = span(i)
        let t = min(1, max(0, (offset - s.y0) / max(1, s.y1 - s.y0)))
        return min(Double(wordCount), Double(lines[i].firstWord) + t * s.words)
    }
}
