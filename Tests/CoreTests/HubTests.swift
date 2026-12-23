import XCTest
@testable import NotchFlowCore

final class HubTests: XCTestCase {
    func testLinksAcceptOnlyWebAddresses() {
        XCTAssertEqual(WebLink.normalise("github.com/x")?.absoluteString, "https://github.com/x")
        XCTAssertEqual(WebLink.normalise("http://localhost:3000")?.port, 3000)
        for bad in ["", "hello", "file:///etc/passwd", "javascript:alert(1)", "a b.com"] {
            XCTAssertNil(WebLink.normalise(bad), bad)
        }
    }

    func testShelfExpiresAfterLifetimeUnlessPinned() {
        var shelf = Shelf()
        let start = Date(timeIntervalSince1970: 0)
        shelf.add(ShelfItem(path: "/a", added: start))
        shelf.add(ShelfItem(path: "/b", added: start.addingTimeInterval(30)))
        shelf.add(ShelfItem(path: "/c", added: start))
        XCTAssertFalse(shelf.add(ShelfItem(path: "/a", added: start)))
        shelf.togglePin("/c")
        XCTAssertEqual(shelf.expire(at: start.addingTimeInterval(59), lifetime: 60), [])
        XCTAssertEqual(shelf.expire(at: start.addingTimeInterval(61), lifetime: 60).map(\.path), ["/a"])
        XCTAssertEqual(shelf.items.map(\.path), ["/c", "/b"])
    }

    func testActionsMatchFileTypes() {
        let png = URL(fileURLWithPath: "/x/a.png"), pdf = URL(fileURLWithPath: "/x/b.pdf")
        let doc = URL(fileURLWithPath: "/x/c.docx"), zip = URL(fileURLWithPath: "/x/d.zip")
        func actions(_ urls: [URL]) -> Set<FileAction> { Set(FileAction.allCases.filter { $0.applies(to: urls) }) }
        XCTAssertTrue(actions([png]).isSuperset(of: [.toJPEG, .toPDF, .removeBackground, .zip]))
        XCTAssertFalse(actions([png]).contains(.toPNG))
        XCTAssertTrue(actions([png, pdf]).contains(.combinePDF))
        XCTAssertTrue(actions([pdf]).isSuperset(of: [.pdfToImages, .splitPDF, .compress]))
        XCTAssertTrue(actions([doc]).contains(.toPDF))
        XCTAssertTrue(actions([zip]).contains(.unzip))
        for name in ["a.pptx", "a.xlsx", "a.pages", "a.key", "a.numbers"] {
            XCTAssertTrue(actions([URL(fileURLWithPath: "/x/" + name)]).contains(.toPDF), name)
        }
        XCTAssertFalse(actions([png, zip]).contains(.unzip))
        XCTAssertTrue(actions([]).isEmpty)
    }

    func testOutputNeverOverwrites() {
        let folder = URL(fileURLWithPath: "/t")
        let taken: Set<String> = ["/t/a.pdf", "/t/a 2.pdf"]
        XCTAssertEqual(OutputName.unique("a", ext: "pdf", in: folder) { taken.contains($0.path) }.path, "/t/a 3.pdf")
    }

    func testClaudeLimits() {
        let json = #"{"cwd":"/x","rate_limits":{"five_hour":{"used_percentage":34,"resets_at":2000},"seven_day":{"used_percentage":12.5,"resets_at":9000}}}"#
        let limits = ClaudeLimits.parse(Data(json.utf8))!
        XCTAssertEqual(limits.fiveHour?.current(at: Date(timeIntervalSince1970: 1000)), 34)
        XCTAssertEqual(limits.fiveHour?.current(at: Date(timeIntervalSince1970: 2001)), 0)
        XCTAssertEqual(limits.sevenDay?.used, 12.5)
        XCTAssertNotNil(ClaudeLimits.parse(Data(#"{"five_hour":{"used_percentage":1,"resets_at":5}}"#.utf8)))
        XCTAssertNil(ClaudeLimits.parse(Data(#"{"model":"x"}"#.utf8)))
    }

    func testStatusLineInstallKeepsOtherSettings() throws {
        let original = Data(#"{"model":"opus"}"#.utf8)
        let added = try StatusLineSetup.install(into: original, command: "mine")
        let object = try JSONSerialization.jsonObject(with: added) as! [String: Any]
        XCTAssertEqual(object["model"] as? String, "opus")
        XCTAssertNotNil(object["statusLine"])
        let removed = try JSONSerialization.jsonObject(with: StatusLineSetup.remove(from: added, command: "mine")) as! [String: Any]
        XCTAssertNil(removed["statusLine"])
        XCTAssertThrowsError(try StatusLineSetup.install(into: added, command: "other"))
        XCTAssertThrowsError(try StatusLineSetup.install(into: Data("{oops".utf8), command: "mine"))
    }

    func testIMAPQuotingRefusesLineBreaks() {
        XCTAssertEqual(IMAPParse.quoted(#"a"b\c"#), #""a\"b\\c""#)
        XCTAssertNil(IMAPParse.quoted("a\r\nA1 DELETE INBOX"))
    }

    func testIMAPSearchAndFetch() {
        XCTAssertEqual(IMAPParse.searchResult("* SEARCH 4 9 12\r\nA3 OK\r\n"), ["4", "9", "12"])
        XCTAssertEqual(IMAPParse.searchResult("* SEARCH\r\nA3 OK\r\n"), [])
        let headers = "From: =?UTF-8?B?4KSw4KS14KS/?= <r@example.com>\r\nSubject: =?utf-8?Q?Caf=C3=A9?=\r\n =?utf-8?Q?_menu?=\r\nMessage-ID: <abc@x>\r\n\r\n"
        let response = "* 1 FETCH (UID 9 BODY[HEADER.FIELDS (FROM SUBJECT MESSAGE-ID)] {\(headers.utf8.count)}\r\n\(headers))\r\nA4 OK\r\n"
        let mail = IMAPParse.fetchResult(Data(response.utf8))
        XCTAssertEqual(mail.count, 1)
        XCTAssertEqual(mail.first?.uid, "9")
        XCTAssertEqual(mail.first?.sender, "रवि")
        XCTAssertEqual(mail.first?.subject, "Café menu")
        XCTAssertEqual(mail.first?.messageID, "abc@x")
        XCTAssertEqual(IMAPParse.fetchResult(Data("* 1 FETCH (UID 1 {999}\r\nshort".utf8)), [])
    }

    func testWeather() {
        let data = Data(#"{"current":{"temperature_2m":6.2,"weather_code":0,"is_day":0}}"#.utf8)
        XCTAssertEqual(WeatherNow.parse(data)?.summary.symbol, "moon.stars.fill")
        XCTAssertNil(WeatherNow.parse(Data("{}".utf8)))
    }

    func testHubSettingsGainDefaults() throws {
        let settings = try HubSettings.decode(Data(#"{"weatherCity":"Pune"}"#.utf8))
        XCTAssertEqual(settings.weatherCity, "Pune")
        XCTAssertEqual(settings.shelfSeconds, 60)
        XCTAssertFalse(settings.openOnHover)
        XCTAssertEqual(settings.links.count, 3)
    }

    func testDraggedDashboardStaysOnAScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let home = CGRect(x: 265, y: 500, width: 940, height: 456)
        func moved(_ x: CGFloat, _ y: CGFloat, screens: [CGRect] = [screen]) -> CGRect {
            DashboardPlace.moved(home, by: CGSize(width: x, height: y), margin: 30, screens: screens)
        }
        XCTAssertEqual(moved(0, 0), home)
        XCTAssertEqual(moved(-100, -200), home.offsetBy(dx: -100, dy: -200))
        // The top stays on the screen; sides and bottom may hang off by the clear margin only.
        XCTAssertEqual(moved(0, 300), home)
        XCTAssertEqual(moved(-5000, 0).minX, -30)
        XCTAssertEqual(moved(5000, 0).maxX, 1500)
        XCTAssertEqual(moved(0, -5000).minY, -30)
        // Onto a second display to the right, and back home when no display is left.
        let second = CGRect(x: 1470, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(moved(1800, 0, screens: [screen, second]), home.offsetBy(dx: 1800, dy: 0))
        XCTAssertEqual(moved(1800, 0, screens: []), home)

        XCTAssertEqual(DashboardPlace.snapped(CGSize(width: 9, height: -12)), .zero)
        XCTAssertEqual(DashboardPlace.snapped(CGSize(width: 9, height: -40)), CGSize(width: 9, height: -40))
    }

    func testModelMenu() {
        var settings = HubSettings()
        XCTAssertEqual(settings.modelChoices(local: []).map(\.title), ["Ollama, when it is running"])
        let local = ["qwen3:8b", "llama3.2:3b"]
        // Without a key, a cloud model is not offered.
        XCTAssertEqual(settings.modelChoices(local: local).map(\.title), local)
        XCTAssertEqual(settings.modelChoices(local: local).filter(\.chosen).map(\.title), ["llama3.2:3b"])
        settings.choose(settings.modelChoices(local: local)[0])
        XCTAssertEqual(settings.assistantBackend, AssistantBackend(model: "qwen3:8b"))
        XCTAssertEqual(settings.modelChoices(local: local).filter(\.chosen).map(\.title), ["qwen3:8b"])

        settings.assistantKeys = [.claude, .other]   // "other" has a key but no model name yet
        let choices = settings.modelChoices(local: local)
        XCTAssertEqual(choices.map(\.title), local + ["Claude · claude-opus-5-6"])
        settings.choose(choices[2])
        XCTAssertEqual(settings.assistantBackend.provider, .claude)
        XCTAssertEqual(settings.localModel, "qwen3:8b")
        XCTAssertEqual(settings.modelChoices(local: local).filter(\.chosen).map(\.title), ["Claude · claude-opus-5-6"])
        settings.otherModel = "some-model"
        XCTAssertEqual(settings.modelChoices(local: local).last?.title, "Other · some-model")
    }

    func testAssistantStaysOnThisMacUntilACloudModelIsChosen() throws {
        var settings = try HubSettings.decode(Data(#"{"weatherCity":"Pune"}"#.utf8))
        XCTAssertEqual(settings.assistantBackend, AssistantBackend())
        XCTAssertTrue(settings.assistantKeys.isEmpty)
        settings.localModel = "qwen2.5:latest"
        XCTAssertEqual(settings.assistantBackend, AssistantBackend(model: "qwen2.5:latest"))
        settings.assistantProvider = .claude
        XCTAssertEqual(settings.assistantBackend,
                       AssistantBackend(provider: .claude, model: "claude-opus-5-6", address: "https://api.anthropic.com/v1"))
        settings.assistantProvider = .other
        settings.otherModel = " some-model "
        settings.assistantKeys = [.other]
        let saved = try HubSettings.decode(JSONEncoder().encode(settings))
        XCTAssertEqual(saved, settings)
        XCTAssertEqual(saved.assistantBackend.model, "some-model")
    }
}
