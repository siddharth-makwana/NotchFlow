import XCTest
@testable import NotchFlowCore

final class ParserTests: XCTestCase {
    func testWordsAndMarkers() {
        let doc = ScriptDocument.parse("Hello, world. [Pause] It’s me — [Long Pause] bye [smile] [Pause 2.5s]")
        XCTAssertEqual(doc.words.map(\.normalized), ["hello", "world", "its", "me", "bye"])
        XCTAssertEqual(doc.pauses, [2: 2, 4: 4, 5: 2.5])
        XCTAssertEqual(doc.markers.count, 4)
    }

    func testUnclosedBracketIsText() {
        XCTAssertEqual(ScriptDocument.parse("a [b\nc").words.map(\.normalized), ["a", "b", "c"])
    }

    func testHindiKeepsVowelSigns() {
        let doc = ScriptDocument.parse("नमस्ते दुनिया। [Short Pause] आप कैसे हैं?")
        XCTAssertEqual(doc.words.map(\.normalized), ["नमस्ते", "दुनिया", "आप", "कैसे", "हैं"])
        XCTAssertEqual(doc.pauses, [2: 1])
    }

    func testRangesPointIntoSource() {
        let text = "😀 one [Pause] two"
        let doc = ScriptDocument.parse(text)
        XCTAssertEqual(doc.words.map { (text as NSString).substring(with: $0.range) }, ["one", "two"])
    }

    func testDurationAndRemaining() {
        let doc = ScriptDocument.parse(Array(repeating: "word", count: 140).joined(separator: " ") + " [Pause]")
        XCTAssertEqual(doc.duration(wpm: 140), 62, accuracy: 0.001)
        XCTAssertEqual(doc.remaining(from: 70, wpm: 140), 32, accuracy: 0.001)
        XCTAssertEqual(TimeText.format(62), "1:02")
        XCTAssertEqual(TimeText.format(3723), "1:02:03")
    }

    func testMarkdownStripping() {
        let out = MarkdownStripper.plainText("# Title\n\n- **bold** and *it* [link](http://x) `code`\n> quote [Pause]")
        XCTAssertEqual(out, "Title\n\nbold and it link code\nquote [Pause]")
    }

    func testVeryLongScript() {
        let doc = ScriptDocument.parse(String(repeating: "alpha beta gamma. ", count: 20_000))
        XCTAssertEqual(doc.wordCount, 60_000)
    }
}

final class ScrollTests: XCTestCase {
    func testAdvanceRate() {
        var e = ScrollEngine(); e.load(wordCount: 100, pauses: [:])
        for _ in 0..<600 { e.advance(by: 0.1, wpm: 120) }
        XCTAssertEqual(e.progress, 100, accuracy: 0.001)
        XCTAssertTrue(e.isFinished)
    }

    func testPauseHoldsThenContinues() {
        var e = ScrollEngine(); e.load(wordCount: 10, pauses: [2: 2])
        e.advance(by: 2, wpm: 60)
        XCTAssertEqual(e.progress, 2, accuracy: 0.001)
        e.advance(by: 1.5, wpm: 60)
        XCTAssertEqual(e.progress, 2, accuracy: 0.001)
        e.advance(by: 1.5, wpm: 60)
        XCTAssertEqual(e.progress, 3, accuracy: 0.001)
    }

    func testSeekRearmsLaterPauses() {
        var e = ScrollEngine(); e.load(wordCount: 10, pauses: [2: 2])
        e.advance(by: 10, wpm: 60)
        e.seek(to: 1)
        e.advance(by: 2, wpm: 60)
        XCTAssertEqual(e.progress, 2, accuracy: 0.001)
        e.seek(to: 2)
        e.advance(by: 1, wpm: 60)
        XCTAssertEqual(e.progress, 3, accuracy: 0.001)
    }

    func testSeekClamps() {
        var e = ScrollEngine(); e.load(wordCount: 5, pauses: [:])
        e.seek(to: -3); XCTAssertEqual(e.progress, 0)
        e.seek(to: 99); XCTAssertEqual(e.progress, 5)
    }

    func testLineMapRoundTripAndMonotonic() {
        let map = LineMap(lines: [.init(firstWord: 0, top: 0, height: 20),
                                  .init(firstWord: 4, top: 20, height: 20),
                                  .init(firstWord: 9, top: 60, height: 20)], wordCount: 12)
        var last = -1.0
        for i in 0...120 {
            let p = Double(i) / 10, y = map.offset(forProgress: p)
            XCTAssertGreaterThanOrEqual(y, last)
            XCTAssertEqual(map.progress(forOffset: y), p, accuracy: 0.001)
            last = y
        }
        XCTAssertEqual(map.offset(forProgress: 12), 80, accuracy: 0.001)
    }
}

final class ScrollTargetTests: XCTestCase {
    func testCurrentLineStaysFullyVisible() {
        // Line 2 follows a wide paragraph gap.
        let map = LineMap(lines: [.init(firstWord: 0, top: 0, height: 20), .init(firstWord: 5, top: 20, height: 20),
                                  .init(firstWord: 10, top: 80, height: 20), .init(firstWord: 15, top: 100, height: 20)],
                          wordCount: 20)
        for above in 0...2 {
            var last = 0.0
            for i in 0...199 {
                let target = map.scrollTarget(forProgress: Double(i) / 10, lineHeight: 20, linesAbove: above)
                let onScreen = target.focus - target.offset
                // The first lines of a script cannot sit lower than they start.
                XCTAssertGreaterThanOrEqual(onScreen, min(Double(above) * 20, target.focus) - 0.001)
                XCTAssertGreaterThanOrEqual(target.offset, last)
                last = target.offset
            }
        }
    }
}

final class AlignerTests: XCTestCase {
    let script = """
    This is NotchFlow. It is a tiny Mac app that keeps your script right below the camera notch.
    You can keep eye contact while you read. The text follows your voice as you speak, and it waits
    when you stop to think. Thank you for watching this short demonstration of the app.
    """
    var words: [String] { ScriptDocument.parse(script).words.map(\.normalized) }

    /// Feeds a growing transcript like a partial-result recogniser does.
    func read(_ spoken: [String], into aligner: inout SpeechAligner) {
        for i in 1...spoken.count { aligner.update(heard: Array(spoken[0..<i])) }
    }

    func testExactReading() {
        var a = SpeechAligner(words: words)
        read(words, into: &a)
        XCTAssertEqual(a.position, words.count)
    }

    func testNoisyReading() {
        var spoken = words
        spoken[5] = "tidy"; spoken.remove(at: 12); spoken.insert("um", at: 20); spoken[30] = "tex"
        var a = SpeechAligner(words: words)
        read(spoken, into: &a)
        XCTAssertEqual(a.position, words.count)
    }

    func testAdLibDoesNotMoveFar() {
        var a = SpeechAligner(words: words)
        read(Array(words[0..<10]), into: &a)
        let before = a.position
        read(SpeechAligner.words(in: "sorry one second the dog is barking outside again"), into: &a)
        XCTAssertLessThanOrEqual(abs(a.position - before), 2)
    }

    func testSkippingAhead() {
        var a = SpeechAligner(words: words)
        read(Array(words[0..<5]), into: &a)
        read(Array(words[40..<52]), into: &a)
        XCTAssertEqual(a.position, 52)
    }

    func testRepeatedCommonWordsDoNotJump() {
        var a = SpeechAligner(words: words)
        a.update(heard: ["the"])
        XCTAssertEqual(a.position, 0)
    }

    func testHindi() {
        let hindi = ScriptDocument.parse("नमस्ते दोस्तों आज हम एक नया ऐप देखेंगे जो बहुत आसान है").words.map(\.normalized)
        var a = SpeechAligner(words: hindi)
        read(SpeechAligner.words(in: "नमस्ते दोस्तों आज हम एक नया ऐप"), into: &a)
        XCTAssertEqual(a.position, 7)
    }
}

final class VoiceTests: XCTestCase {
    func run(_ d: inout VoiceActivityDetector, _ level: Double, _ seconds: Double) {
        for _ in 0..<Int((seconds / 0.02).rounded()) { d.process(level: level, dt: 0.02) }
    }

    func testStartsAndStopsAfterSilence() {
        var d = VoiceActivityDetector(sensitivity: 0.6, silenceDuration: 0.8)
        run(&d, -65, 1); XCTAssertFalse(d.isSpeaking)
        run(&d, -20, 0.3); XCTAssertTrue(d.isSpeaking)
        run(&d, -65, 0.4); XCTAssertTrue(d.isSpeaking)
        run(&d, -65, 0.6); XCTAssertFalse(d.isSpeaking)
        run(&d, -20, 0.2); XCTAssertTrue(d.isSpeaking)
    }

    func testClickIsIgnored() {
        var d = VoiceActivityDetector()
        run(&d, -65, 1); run(&d, -10, 0.04)
        XCTAssertFalse(d.isSpeaking)
    }

    func testSteadyNoiseIsAbsorbed() {
        var d = VoiceActivityDetector(sensitivity: 0.6)
        run(&d, -42, 40)
        XCTAssertFalse(d.isSpeaking)
        run(&d, -18, 0.3)
        XCTAssertTrue(d.isSpeaking)
    }

    func testSensitivityChangesThreshold() {
        XCTAssertLessThan(VoiceActivityDetector(sensitivity: 1).threshold,
                          VoiceActivityDetector(sensitivity: 0).threshold)
    }
}

final class LayoutTests: XCTestCase {
    let frame = CGRect(x: 0, y: 0, width: 1470, height: 956)
    var screen: ScreenGeometry {
        ScreenGeometry(frame: frame, visibleFrame: CGRect(x: 0, y: 0, width: 1470, height: 923),
                       notch: ScreenGeometry.notchRect(frame: frame, topInset: 32,
                                                       leftArea: CGRect(x: 0, y: 924, width: 645.5, height: 32),
                                                       rightArea: CGRect(x: 824.5, y: 924, width: 645.5, height: 32)))
    }

    func testNotchDetection() {
        XCTAssertEqual(screen.notch, CGRect(x: 645.5, y: 924, width: 179, height: 32))
        XCTAssertNil(ScreenGeometry.notchRect(frame: frame, topInset: 0, leftArea: nil, rightArea: nil))
    }

    func testNotchPlacementHugsTopAndCentres() {
        let r = OverlayLayout.frame(placement: .notch, size: CGSize(width: 520, height: 100),
                                    offset: CGPoint(x: 50, y: 50), floatingOrigin: nil, screen: screen)
        XCTAssertEqual(r.maxY, 956)
        XCTAssertEqual(r.height, 132)
        XCTAssertEqual(r.midX, 735, accuracy: 0.5)
    }

    func testEveryPlacementStaysOnScreen() {
        let external = ScreenGeometry(frame: CGRect(x: 1470, y: -100, width: 1920, height: 1080),
                                      visibleFrame: CGRect(x: 1470, y: -100, width: 1920, height: 1055), notch: nil)
        for s in [screen, external] {
            for p in Placement.allCases {
                let r = OverlayLayout.frame(placement: p, size: CGSize(width: 600, height: 150),
                                            offset: CGPoint(x: 5000, y: -5000),
                                            floatingOrigin: CGPoint(x: -999, y: 9999), screen: s)
                XCTAssertTrue(s.frame.contains(r), "\(p) \(r)")
            }
        }
    }
}

final class ShortcutTests: XCTestCase {
    func testDefaultsAreUniqueValidAndComplete() {
        let map = Shortcut.defaults
        XCTAssertEqual(map.count, ShortcutAction.allCases.count)
        for action in ShortcutAction.allCases {
            let s = map[action.rawValue]!
            XCTAssertTrue(s.isValidGlobal)
            XCTAssertNil(Shortcut.conflict(s, for: action, in: map))
        }
        XCTAssertEqual(map["playPause"]!.display, "⇧⌘P")
    }

    func testConflictDetected() {
        let p = Shortcut.defaults["playPause"]!
        XCTAssertEqual(Shortcut.conflict(p, for: .restart, in: Shortcut.defaults), .playPause)
        XCTAssertFalse(Shortcut(keyCode: 0, modifiers: Shortcut.shift, label: "A").isValidGlobal)
    }
}

final class PersistenceTests: XCTestCase {
    var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testLibraryRoundTrip() throws {
        let store = FileStore(directory: dir)
        var library = Library(scripts: [Script(title: "A", text: "नमस्ते [Pause]")])
        library.scripts[0].position = 3.5
        try store.save(library, as: "library.json")
        XCTAssertEqual(store.load("library.json") { try JSONDecoder().decode(Library.self, from: $0) }, library)
    }

    func testDamagedFileFallsBackToBackup() throws {
        let store = FileStore(directory: dir)
        try store.save(Library(scripts: [Script(title: "first")]), as: "library.json")
        try store.save(Library(scripts: [Script(title: "second")]), as: "library.json")
        try Data("{broken".utf8).write(to: dir.appendingPathComponent("library.json"))
        let loaded = store.load("library.json") { try JSONDecoder().decode(Library.self, from: $0) }
        XCTAssertEqual(loaded?.scripts.first?.title, "first")
    }

    func testSettingsRoundTripAndMissingKeys() throws {
        var s = AppSettings()
        s.wpm = 180; s.look.fontSize = 33; s.displayProfiles["x"] = DisplayProfile()
        XCTAssertEqual(try SettingsCodec.decode(JSONEncoder().encode(s)), s)
        let partial = try SettingsCodec.decode(Data(#"{"wpm":99,"look":{"fontSize":40}}"#.utf8))
        XCTAssertEqual(partial.wpm, 99)
        XCTAssertEqual(partial.look.fontSize, 40)
        XCTAssertEqual(partial.look.backgroundColor, "#000000")
        XCTAssertEqual(partial.shortcuts, Shortcut.defaults)
    }

    func testSearchRecentAndUniqueTitle() {
        var a = Script(title: "Keynote", text: "hello"); a.lastOpened = Date(timeIntervalSince1970: 1)
        let b = Script(title: "Demo", text: "world")
        let library = Library(scripts: [a, b])
        XCTAssertEqual(library.search("WORL").map(\.title), ["Demo"])
        XCTAssertEqual(library.recent.map(\.title), ["Demo", "Keynote"])
        XCTAssertEqual(library.uniqueTitle("Demo"), "Demo 2")
    }
}
