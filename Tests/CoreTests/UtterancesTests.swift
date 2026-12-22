import XCTest
@testable import NotchFlowCore

final class UtterancesTests: XCTestCase {
    private let silence = [Float](repeating: 0, count: 1600)
    private let voice = (0..<1600).map { Float(sin(Double($0) * 0.2)) * 0.2 }

    private func feed(_ chunks: [[Float]]) -> [[Float]] {
        var cutter = Utterances()
        return chunks.compactMap { cutter.add($0) }
    }

    func testAPauseEndsASentence() {
        let sentences = feed(repeated(silence, 20) + repeated(voice, 10) + repeated(silence, 12) + repeated(voice, 8) + repeated(silence, 12))
        XCTAssertEqual(sentences.count, 2)
        XCTAssertLessThan(sentences[0].count, 1600 * 24, "long silence before the voice is not kept")
    }

    func testClicksAndSilenceAreIgnored() {
        XCTAssertTrue(feed(repeated(silence, 50)).isEmpty)
        XCTAssertTrue(feed([voice] + repeated(silence, 20)).isEmpty)
    }

    func testEndlessTalkIsCut() {
        XCTAssertEqual(feed(repeated(voice, 320)).count, 2)
    }

    private func repeated(_ chunk: [Float], _ times: Int) -> [[Float]] { Array(repeating: chunk, count: times) }
}
