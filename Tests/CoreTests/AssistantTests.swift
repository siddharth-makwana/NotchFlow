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

    func testModelChoice() {
        XCTAssertEqual(AssistantText.pickModel(["qwen2.5:latest", "llama3.2:latest"]), "llama3.2:latest")
        XCTAssertEqual(AssistantText.pickModel(["nomic-embed-text", "qwen2.5"]), "qwen2.5")
        XCTAssertNil(AssistantText.pickModel(["nomic-embed-text"]))
    }
}
