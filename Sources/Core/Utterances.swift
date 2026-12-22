import Foundation

/// Cuts a stream of 16 kHz samples into sentences at the pauses.
public struct Utterances {
    public static let sampleRate = 16_000
    private let quietToEnd = sampleRate                 // 1 s of silence ends a sentence
    private let shortest = sampleRate * 3 / 10          // less voice than this is a click or a cough
    private let longest = sampleRate * 15               // someone who never pauses is cut here
    private let leadIn = sampleRate * 3 / 10            // kept from before the voice began

    private var samples: [Float] = []
    private var voiced = 0
    private var quiet = 0
    private var floor: Float = 0.001

    public init() {}

    /// Voice is coming in right now.
    public var isSpeaking: Bool { voiced > 0 && quiet < Self.sampleRate / 2 }

    /// Returns a sentence when one has just ended. Feed it chunks of about 0.1 s or less.
    public mutating func add(_ chunk: [Float]) -> [Float]? {
        guard !chunk.isEmpty else { return nil }
        let level = (chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count)).squareRoot()
        // The room's own noise sets the bar: it falls at once and creeps up slowly.
        // About 2% a second, however small the chunks are.
        floor = level < floor ? level : floor * pow(1.002, Float(chunk.count) / 1600)
        let speaking = level > max(0.004, min(floor, 0.02) * 3)

        samples += chunk
        if speaking {
            voiced += chunk.count
            quiet = 0
        } else if voiced > 0 {
            quiet += chunk.count
        } else if samples.count > leadIn {
            samples.removeFirst(samples.count - leadIn)
        }
        guard voiced > 0, quiet >= quietToEnd || samples.count >= longest else { return nil }
        let sentence = voiced >= shortest ? samples : nil
        samples = []
        voiced = 0
        quiet = 0
        return sentence
    }
}
