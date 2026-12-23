import AppKit
import Network
import PDFKit
import SwiftUI

/// Dashboard checks, run by `--selftest` after the teleprompter's. Uses only temporary files,
/// a private pasteboard, a temporary home folder and a mail server on this Mac.
final class HubSelfTest {
    private let model: HubModel
    private let prompter: Prompter
    private let output: URL
    private let record: (String, Bool, String) -> Void
    private let work: URL

    init(model: HubModel, prompter: Prompter, output: URL, record: @escaping (String, Bool, String) -> Void) {
        self.model = model
        self.prompter = prompter
        self.output = output
        self.record = record
        work = output.appendingPathComponent("hub-work-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    private func check(_ name: String, _ passed: Bool, _ detail: String = "") { record(name, passed, detail) }

    @MainActor private func watcher() async {
        let folder = work.appendingPathComponent("shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let watcher = ScreenshotWatcher()
        var seen: [String] = []
        watcher.onFile = { seen.append($0.lastPathComponent) }
        watcher.start(folder: folder, clipboard: false)
        await wait(0.5)
        let source = image("plain.png", width: 60, height: 40, alpha: false)
        try? FileManager.default.copyItem(at: source, to: folder.appendingPathComponent("holiday.png"))
        for name in ["Screenshot a.png", "Screenshot b.png"] {
            try? FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
            // A copy keeps the old creation date; a new screenshot has the current one.
            try? FileManager.default.setAttributes([.creationDate: Date()],
                                                   ofItemAtPath: folder.appendingPathComponent(name).path)
            await wait(0.3)
        }
        await wait(2)
        watcher.stop()
        check("new screenshots are noticed", seen.sorted() == ["Screenshot a.png", "Screenshot b.png"], "\(seen)")
    }

    private func more() {
        let subject = image("subject.png", width: 400, height: 400, alpha: false)
        let photo = work.appendingPathComponent("noise.png")
        // A picture that does not compress well as PNG.
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 500, pixelsHigh: 500, bitsPerSample: 8,
                                   samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for i in 0..<(rep.bytesPerRow * rep.pixelsHigh) { rep.bitmapData![i] = UInt8.random(in: 0...255) }
        try? rep.representation(using: .png, properties: [:])?.write(to: photo)
        do {
            let out = try FileActions.run(.compress, [photo], nil).files.first
            let before = (try? Data(contentsOf: photo).count) ?? 0
            let after = out.flatMap { try? Data(contentsOf: $0).count } ?? Int.max
            check("compress makes a smaller file", after < before, "\(before) → \(after) bytes")
        } catch {
            check("compress makes a smaller file", false, error.localizedDescription)
        }
        // A flat drawing has no subject: the right outcome is a clear message, not a broken file.
        do {
            let out = try FileActions.run(.removeBackground, [subject], nil).files
            check("background removal runs", !out.isEmpty)
        } catch {
            check("background removal runs", !error.localizedDescription.isEmpty, error.localizedDescription)
        }
    }

    /// The real weather service; only a sample city name is sent.
    @MainActor private func liveWeather() async {
        let service = WeatherService()
        service.refresh(city: "London", fahrenheit: false)
        for _ in 0..<20 where service.now == nil { await wait(0.5) }
        check("live weather loads", service.now != nil && service.place == "London", service.problem ?? "\(service.now?.temperature ?? 0)°")
    }

    /// The model on this Mac, with a typed question; no audio is captured.
    @MainActor private func assistant() async {
        let service = model.assistant
        do {
            let name = try await AssistantService.readyModel()
            check("local model is ready", true, name)
        } catch {
            return check("local model is ready", false, error.localizedDescription)
        }
        service.useForTesting(AssistantBackend(model: (try? await AssistantService.readyModel()) ?? ""))
        service.ask("What is the capital city of France, please?")
        for _ in 0..<120 where service.thinking { await wait(0.5) }
        check("local model answers", service.answer.contains("Paris"), service.answer)
    }

    /// The cloud path, against a stand-in provider on this Mac. No real key is used and nothing leaves the computer.
    @MainActor private func cloudAssistant() async {
        let server = FakeChat()
        guard let port = await server.start() else { return check("cloud test server", false) }
        defer { server.stop() }
        let service = model.assistant
        let address = "http://127.0.0.1:\(port)/v1"
        func ask(_ provider: AssistantProvider, key: String) async {
            service.useForTesting(AssistantBackend(provider: provider, model: "test-model", address: address), key: key)
            service.ask("What is the capital city of France, please?")
            for _ in 0..<40 where service.thinking { await wait(0.25) }
        }
        await ask(.claude, key: "good")
        check("Claude answer is streamed", service.answer == "Paris is the capital." && service.problem == nil,
              service.problem ?? service.answer)
        let sent = server.requests.last ?? ""
        check("Claude request carries key, version and question", sent.contains("POST /v1/messages")
              && sent.lowercased().contains("x-api-key: good") && sent.lowercased().contains("anthropic-version: 2026-10-21")
              && sent.contains("capital city of France"))
        await ask(.other, key: "good")
        check("OpenAI-compatible answer is streamed", service.answer == "Paris is the capital." && service.problem == nil,
              service.problem ?? service.answer)
        check("OpenAI-compatible request carries the key", (server.requests.last ?? "").contains("POST /v1/chat/completions")
              && (server.requests.last ?? "").lowercased().contains("authorization: bearer good"))
        await ask(.claude, key: "bad")
        check("refused API key is reported", service.problem?.contains("API key") == true && service.answer.isEmpty, service.problem ?? "")
        await ask(.claude, key: "decline")
        check("declined answer is not shown", service.problem?.contains("declined") == true && service.answer.isEmpty,
              service.problem ?? service.answer)
        service.useForTesting(AssistantBackend())
    }

    /// Presses the resize bar and drags it `distance` points up (negative is down).
    @MainActor private func dragBar(of panel: NSPanel, by distance: CGFloat) {
        let from = NSPoint(x: panel.frame.width / 2, y: HubPanelController.margin + HubPanelController.tabsHeight + 8)
        let top = panel.frame.maxY
        let start = panel.convertPoint(toScreen: from).y
        func send(_ type: NSEvent.EventType, screenY: CGFloat) {
            let location = NSPoint(x: from.x, y: screenY - (top - panel.frame.height))
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            panel.sendEvent(event)
        }
        send(.leftMouseDown, screenY: start)
        send(.leftMouseDragged, screenY: start + distance)
        send(.leftMouseUp, screenY: start + distance)
    }

    @MainActor func run() async {
        check("no Dock icon", NSApp.activationPolicy() == .accessory)
        await assistant()
        await cloudAssistant()
        await liveWeather()
        await watcher()
        more()
        files()
        shelf()
        claude()
        awake()
        await mail()
        await interface()
    }

    // MARK: Files

    private func image(_ name: String, width: Int, height: Int, alpha: Bool, text: String = "") -> URL {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha ? 0 : 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 4, height: height / 4))
        if !text.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            (text as NSString).draw(at: NSPoint(x: 40, y: height / 2),
                                    withAttributes: [.font: NSFont.boldSystemFont(ofSize: 56), .foregroundColor: NSColor.black])
            NSGraphicsContext.restoreGraphicsState()
        }
        let url = work.appendingPathComponent(name)
        let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try? data.write(to: url)
        return url
    }

    private func files() {
        let picture = image("sample.png", width: 800, height: 400, alpha: true, text: "NOTCH FLOW 2026")
        let second = image("second.png", width: 300, height: 300, alpha: false)
        let document = work.appendingPathComponent("letter.txt")
        try? String(repeating: "A line of a letter that will become a PDF page.\n", count: 120)
            .write(to: document, atomically: true, encoding: .utf8)
        let originals = [picture, second, document].map { try? Data(contentsOf: $0) }

        func run(_ action: FileAction, _ urls: [URL]) -> [URL] {
            do { return try FileActions.run(action, urls, nil).files }
            catch { check("action \(action.rawValue)", false, error.localizedDescription); return [] }
        }
        func size(_ url: URL?) -> CGSize {
            guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let i = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return .zero }
            return CGSize(width: i.width, height: i.height)
        }

        let jpeg = run(.toJPEG, [picture]).first
        let corner = jpeg.flatMap { NSBitmapImageRep(data: (try? Data(contentsOf: $0)) ?? Data()) }?
            .colorAt(x: 790, y: 5)
        check("PNG to JPEG, transparency on white", size(jpeg) == CGSize(width: 800, height: 400)
              && (corner?.brightnessComponent ?? 0) > 0.95)
        check("second conversion keeps the first", run(.toJPEG, [picture]).first?.lastPathComponent == "sample 2.jpg")
        check("PNG to HEIC", size(run(.toHEIC, [picture]).first) == CGSize(width: 800, height: 400))
        if let jpeg { check("JPEG to PNG", size(run(.toPNG, [jpeg]).first) == CGSize(width: 800, height: 400)) }
        check("half size", size(run(.halve, [picture]).first) == CGSize(width: 400, height: 200))

        let single = run(.toPDF, [picture]).first
        check("image to PDF", single.flatMap(PDFDocument.init(url:))?.pageCount == 1)
        let letter = run(.toPDF, [document]).first
        let pages = letter.flatMap(PDFDocument.init(url:))
        check("text to paginated PDF", (pages?.pageCount ?? 0) > 1 && pages?.string?.contains("become a PDF") == true,
              "\(pages?.pageCount ?? 0) pages")
        if let single, let letter {
            let combined = run(.combinePDF, [single, letter, second]).first
            let count = combined.flatMap(PDFDocument.init(url:))?.pageCount
            check("combine into one PDF", count == 2 + (pages?.pageCount ?? 0), "\(count ?? 0) pages")
            let split = run(.splitPDF, [letter]).first
            let parts = split.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }?.count
            check("split PDF", parts == pages?.pageCount)
            let shots = run(.pdfToImages, [letter]).first
            let pngs = shots.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }?.count
            check("PDF to images", pngs == pages?.pageCount)
        }
        let text = (try? FileActions.run(.extractText, [picture], nil))?.clipboardText ?? ""
        check("text read from image", text.uppercased().contains("NOTCH"), text)
        if let single {
            let scanned = (try? FileActions.run(.extractText, [single], nil))?.clipboardText ?? ""
            check("text read from scanned PDF", scanned.uppercased().contains("NOTCH"), scanned)
        }
        let zip = run(.zip, [picture, second]).first
        let unzipped = zip.map { run(.unzip, [$0]).first } ?? nil
        let names = unzipped.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }?.sorted()
        check("zip and unzip", names == ["sample.png", "second.png"], "\(names ?? [])")
        check("originals unchanged", [picture, second, document].map { try? Data(contentsOf: $0) } == originals)
    }

    // MARK: Shelf

    private func shelf() {
        let shot = image("Screenshot test.png", width: 200, height: 120, alpha: false)
        check("screenshot recognised", ScreenshotWatcher.isScreenshot(shot)
              && !ScreenshotWatcher.isScreenshot(work.appendingPathComponent("sample.png")))
        let start = Date()
        model.addToShelf(shot, now: start)
        model.expire(at: start.addingTimeInterval(59))
        let stayed = model.shelf.items.count == 1
        model.expire(at: start.addingTimeInterval(61))
        check("shelf holds 60 s then drops", stayed && model.shelf.items.isEmpty)
        check("expiry keeps the file", FileManager.default.fileExists(atPath: shot.path))
        let board = NSPasteboard(name: NSPasteboard.Name("app.notchflow.selftest"))
        model.copy([shot], to: board)
        check("copy gives file and picture", board.data(forType: .png) != nil && board.string(forType: .fileURL) != nil)
        board.releaseGlobally()
    }

    // MARK: Claude

    private func claude() {
        let home = work.appendingPathComponent("home", isDirectory: true)
        let data = work.appendingPathComponent("data dir's", isDirectory: true)
        try? FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let settings = home.appendingPathComponent(".claude/settings.json")
        try? Data(#"{"model":"opus"}"#.utf8).write(to: settings)
        let service = ClaudeService(directory: data, home: home)
        let problem = service.setConnected(true)
        check("status line added (temporary home)", problem == nil && service.connected, problem ?? "")

        func feed(_ json: String) -> String {
            let process = Process(), input = Pipe(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", service.command]
            process.standardInput = input
            process.standardOutput = out
            try? process.run()
            input.fileHandleForWriting.write(Data(json.utf8))
            try? input.fileHandleForWriting.close()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return text
        }
        let reset = Int(Date().timeIntervalSince1970) + 3600
        let line = feed(#"{"cwd":"/secret","vim":null,"context":{"x":null},"rate_limits":{"five_hour":{"used_percentage":34.4,"resets_at":\#(reset)},"seven_day":{"used_percentage":12,"resets_at":\#(reset)},"spend_limit":null}}"#)
        service.reload()
        check("status line saves limits", service.limits?.fiveHour?.used == 34.4 && service.limits?.sevenDay?.used == 12, line)
        let saved = (try? String(contentsOf: service.file, encoding: .utf8)) ?? ""
        check("only limits are saved", !saved.isEmpty && !saved.contains("secret"))
        _ = feed(#"{"cwd":"/x"}"#)
        service.reload()
        check("no limits keeps last figures", service.limits?.fiveHour?.used == 34.4)
        _ = service.setConnected(false)
        let after = (try? String(contentsOf: settings, encoding: .utf8)) ?? ""
        check("status line removed, settings kept", !service.connected && after.contains("opus"))
    }

    private func awake() {
        func assertions() -> String {
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["-g", "assertions"]
            process.standardOutput = out
            try? process.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return text
        }
        model.awake.start(seconds: 1800)
        let on = assertions().contains("NotchFlow keep awake")
        model.awake.stop()
        check("keep awake on and off", on && !assertions().contains("NotchFlow keep awake"))
    }

    /// The model menu on the AI NotchFlow screen. It is not clicked open here: an open menu waits for the pointer,
    /// which would hold the test up.
    @MainActor private func modelMenu(_ panel: NSPanel) async {
        func find(_ view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton { return button }
            return view.subviews.lazy.compactMap(find).first
        }
        check("model menu is on the AI screen", panel.contentView.flatMap(find) != nil)
        let local = model.assistant.localModels
        guard let other = model.settings.modelChoices(local: local).last(where: { $0.provider == .local && !$0.model.isEmpty }) else { return }
        model.settings.choose(other)
        check("a chosen local model is the one asked", (try? await AssistantService.readyModel(preferred: model.settings.assistantBackend.model)) == other.model,
              other.model)
        model.settings.localModel = ""
        await wait(0.3)
    }

    // MARK: Mail, against a small server on this Mac

    private func mail() async {
        let server = FakeIMAP()
        guard let port = await server.start() else { return check("mail test server", false) }
        defer { server.stop() }
        var client = IMAPClient(host: "127.0.0.1", port: port, tls: false)
        client.port = port
        do {
            let inbox = try await client.inbox(user: "me@example.com", password: "good")
            check("mail unread and headers", inbox.unread == 2 && inbox.messages.map(\.sender) == ["Bea", "Al"],
                  "\(inbox.unread) \(inbox.messages.map(\.sender))")
            check("mail read without marking", server.commands.contains { $0.contains("EXAMINE") }
                  && server.commands.contains { $0.contains("BODY.PEEK") })
        } catch {
            check("mail unread and headers", false, error.localizedDescription)
        }
        do {
            _ = try await client.inbox(user: "me@example.com", password: "bad")
            check("mail refused sign-in reported", false)
        } catch {
            check("mail refused sign-in reported", error.localizedDescription.contains("app password"))
        }
    }

    // MARK: Interface

    @MainActor private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    @MainActor private func interface() async {
        guard let panel = model.panel?.panel, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else {
            return check("dashboard panel", false, "no notched screen")
        }
        check("closed dashboard is notch sized", panel.isVisible && panel.frame.height == screen.safeAreaInsets.top
              && panel.frame.width < 260 && panel.frame.maxY == screen.frame.maxY, "\(panel.frame)")

        // Sample content so the snapshots show a full dashboard.
        let data = model.directory
        let reset = Int(Date().timeIntervalSince1970) + 7200
        try? Data(#"{"five_hour":{"used_percentage":64,"resets_at":\#(reset)},"seven_day":{"used_percentage":31,"resets_at":\#(reset + 200000)}}"#.utf8)
            .write(to: data.appendingPathComponent("claude-limits.json"))
        model.settings.links = ["Claude", "Gmail", "GitHub", "YouTube", "Drive", "Calendar", "Figma", "Notion"]
            .map { WebLink(name: $0, url: "https://example.com") }
        model.settings.gmailAddress = "you@example.com"
        model.settings.weatherCity = "London"
        model.mail.preview(unread: 12, messages: [("Priya Shah", "Build for review today?"),
                                                  ("GitHub", "[NotchFlow] Release 1.0.0 published"),
                                                  ("Sam", "Lunch on Thursday")])
        model.music.preview(title: "Weightless", artist: "Marconi Union")
        model.calendar.preview()
        model.weather.preview(place: "London", WeatherNow(temperature: 7, code: 2, isDay: true))
        for i in 1...7 {
            model.addToShelf(image("Screenshot \(i).png", width: 320, height: 200, alpha: false, text: "Shot \(i)"), pinned: i == 1)
        }

        // Real click events, sent to the panel.
        @MainActor func click(_ point: NSPoint, count: Int) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: panel.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: count, pressure: 1) {
                    panel.sendEvent(event)
                }
                await wait(0.04)
            }
        }
        // Two presses in quick succession, then long enough for the next pair to start afresh.
        @MainActor func doubleTap(_ point: NSPoint) async {
            await click(point, count: 1)
            await click(point, count: 2)
            await wait(0.1)
        }
        let settle = NSEvent.doubleClickInterval + 0.1
        var middle: NSPoint { NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2) }
        await click(middle, count: 1)
        await wait(settle)
        check("one tap on the notch does not open", !model.expanded)
        await doubleTap(middle)
        check("double tap on the notch opens", model.expanded)
        // Held open, since the real pointer is elsewhere during a test.
        model.panel.open(.home, hold: true)
        await wait(settle)
        let margin = HubPanelController.margin, floor = margin + HubPanelController.tabsHeight
        let width = panel.frame.width, height = panel.frame.height
        await click(NSPoint(x: margin + 60, y: floor + 6), count: 1)
        await wait(settle)
        check("a single tap inside keeps it open", model.expanded)
        // Empty places all over the panel, not only its edge.
        let blanks = [("bottom edge", NSPoint(x: margin + 60, y: floor + 6)),
                      ("lower left", NSPoint(x: width * 0.3, y: floor + 30)),
                      ("lower right", NSPoint(x: width * 0.75, y: floor + 25)),
                      ("header", NSPoint(x: margin + 90, y: height - 12)),
                      ("behind the camera", NSPoint(x: width / 2, y: height - 12))]
        for (name, point) in blanks {
            model.panel.open(.home, hold: true)
            await wait(settle)
            await doubleTap(point)
            check("double tap closes from the \(name)", !model.expanded)
        }
        // Closing and opening again with no pause in between.
        await wait(settle)
        model.panel.open(.home, hold: true)
        await wait(0.3)
        await doubleTap(NSPoint(x: margin + 60, y: floor + 6))
        await doubleTap(middle)
        check("opens again straight after closing", model.expanded)
        model.panel.open(.home, hold: true)
        await wait(settle)
        // The Screenshots tab button, the second in the pill under the panel.
        await doubleTap(NSPoint(x: width / 2 - 92, y: margin + HubPanelController.tabsHeight / 2))
        check("double tap on a button does not close", model.expanded && model.tab == .shelf, "\(model.tab)")
        // The close button, at the top left.
        model.panel.open(.home, hold: true)
        await wait(settle)
        await click(NSPoint(x: margin + GlassShell.shoulder + 24, y: height - (model.panel.hasNotch ? model.panel.notch.height : 26) / 2), count: 1)
        await wait(0.2)
        check("one click on the close button closes", !model.expanded)
        model.panel.close()
        await wait(settle)

        model.panel.open(.home, hold: true)
        await wait(0.9)
        check("dashboard opens below the notch", model.expanded && panel.frame.width == HubPanelController.openWidth + HubPanelController.margin * 2
              && panel.frame.maxY == screen.frame.maxY, "\(panel.frame)")
        snapshot(panel, "hub-home")
        model.tab = .widgets
        await wait(0.5)
        snapshot(panel, "hub-widgets")
        model.tab = .home
        await wait(0.3)
        // Bottom bar: the height changes, the top stays on the screen edge.
        let full = panel.frame
        model.panel.resize(from: full.height, by: 120)
        await wait(0.3)
        let short = panel.frame
        snapshot(panel, "hub-short")
        check("dashboard resizes from the bottom", full.height - short.height == 120 && short.maxY == full.maxY
              && short.width == full.width, "\(Int(full.height)) → \(Int(short.height))")
        model.panel.resize(from: short.height, by: 2000)
        check("dashboard height has a floor", panel.frame.height > 150, "\(Int(panel.frame.height))")
        model.panel.resetHeight()
        check("dashboard height resets", panel.frame.height == full.height)
        await wait(0.3)

        // The grip in the top bar: the open dashboard goes where it is dragged, the closed notch stays put.
        func drag(_ x: CGFloat, _ y: CGFloat) async {
            model.panel.beginMove()
            model.panel.move(by: CGSize(width: x / 2, height: y / 2))
            model.panel.move(by: CGSize(width: x, height: y))
            model.panel.endMove()
            await wait(0.3)
        }
        await drag(-120, -150)
        let away = panel.frame
        check("dashboard can be dragged away from the notch", away.minX == full.minX - 120 && away.maxY == full.maxY - 150
              && away.size == full.size, "\(full.origin) → \(away.origin)")
        snapshot(panel, "hub-moved")
        model.panel.close()
        await wait(0.5)
        check("closed, it is the notch again", panel.frame.height == screen.safeAreaInsets.top && panel.frame.maxY == screen.frame.maxY
              && abs(panel.frame.midX - full.midX) < 1, "\(panel.frame)")
        // The window reaches its open size a moment before the dashboard is drawn in it. Nothing may show meanwhile.
        func centreAlpha() -> CGFloat {
            guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return -1 }
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.alphaComponent ?? -1
        }
        let notchFrame = panel.frame
        panel.setFrame(away, display: true)
        await wait(0.2)
        let between = centreAlpha()
        panel.setFrame(notchFrame, display: true)
        model.panel.open(.home, hold: true)
        await wait(0.6)
        check("no black box while the window grows", between == 0 && centreAlpha() > 0.2, "alpha \(between) growing, \(centreAlpha()) open")
        check("it reopens where it was left", panel.frame == away && model.settings.panelOffsetX == -120 && model.settings.panelOffsetY == -150,
              "\(panel.frame)")
        await drag(9000, -9000)
        check("a dragged dashboard stays on the screen", panel.frame.maxX <= screen.frame.maxX + margin && panel.frame.minY >= screen.frame.minY - margin
              && panel.frame.maxY <= screen.frame.maxY, "\(panel.frame)")
        await drag(-9000, 9000)
        check("its top never goes above the screen", panel.frame.maxY == screen.frame.maxY && panel.frame.minX == screen.frame.minX - margin,
              "\(panel.frame)")
        model.panel.resetPosition()
        await wait(0.3)
        check("a double-click on the grip returns it to the notch", panel.frame == full && model.settings.panelOffsetX == 0, "\(panel.frame)")
        func has<T: NSView>(_ type: T.Type, in view: NSView) -> Bool { view is T || view.subviews.contains { has(type, in: $0) } }
        check("the grip is in the top bar", panel.contentView.map { has(HubMoveHandle.Handle.self, in: $0) } ?? false)

        // The AI screen, with real drag events on the bar.
        model.panel.open(.assistant, hold: true)
        await wait(0.5)
        let tall = panel.frame
        dragBar(of: panel, by: 500)
        await wait(0.4)
        check("AI screen shrinks by dragging", panel.frame.height < tall.height - 150 && panel.frame.maxY == tall.maxY,
              "\(Int(tall.height)) → \(Int(panel.frame.height))")
        snapshot(panel, "hub-ai-short")
        let small = panel.frame.height
        dragBar(of: panel, by: -100)
        await wait(0.4)
        check("AI screen grows by dragging", panel.frame.height == small + 100, "\(Int(small)) → \(Int(panel.frame.height))")
        model.panel.resetHeight()
        model.tab = .home
        await wait(0.3)
        check("other screens keep their own height", panel.frame.height == full.height)

        model.panel.open(.shelf, hold: true)
        await wait(0.6)
        snapshot(panel, "hub-shelf")
        // Tick two shots and make one PDF of them.
        let picks = model.shelf.items.suffix(3).map(\.path)
        picks.forEach { model.toggleSelection($0) }
        await wait(0.5)
        snapshot(panel, "hub-selected")
        model.expire(at: Date().addingTimeInterval(3600))
        check("selected shots do not expire", model.shelf.items.count == 3, "\(model.shelf.items.count) left")
        let order = model.selectedURLs.map(\.lastPathComponent)
        model.makePDF()
        await wait(2)
        let made = model.shelf.items.first.map { URL(fileURLWithPath: $0.path) }
        let pages = made.flatMap(PDFDocument.init(url:))?.pageCount
        check("selected screenshots become one PDF", made?.pathExtension == "pdf" && pages == 3 && model.selection.isEmpty,
              "\(pages ?? 0) pages from \(order)")

        // A kept file comes back after a restart, and a tap on the notch shows it.
        let kept = image("Screenshot kept.png", width: 100, height: 80, alpha: false)
        model.addToShelf(kept, pinned: true)
        let restarted = HubModel(directory: model.directory, prompter: prompter, testing: true)
        restarted.restorePinned()
        check("kept files survive a restart", restarted.shelf.items.map(\.path).contains(kept.path),
              "\(restarted.shelf.items.count) restored")
        model.panel.close()
        await wait(0.2)
        await wait(NSEvent.doubleClickInterval + 0.1)
        await click(NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2), count: 1)
        await click(NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2), count: 2)
        await wait(0.1)
        check("double tap opens the shelf when it holds files", model.expanded && model.tab == .shelf)

        model.offer([kept], running: .toJPEG)
        await wait(1.5)
        check("choosing a file runs the action", model.shelf.items.first?.path.hasSuffix(".jpg") == true && model.tab == .shelf,
              model.shelf.items.first?.path ?? "none")

        model.panel.open(.drop, hold: true)
        await wait(0.4)
        snapshot(panel, "hub-drop")
        model.dropped = [work.appendingPathComponent("sample.png")]
        await wait(0.4)
        snapshot(panel, "hub-actions")
        model.dropped = []
        model.message = nil
        model.panel.open(.home, hold: true)
        await wait(0.6)
        snapshot(panel, "hub-home")

        model.panel.open(.assistant, hold: true)
        await wait(0.5)
        snapshot(panel, "hub-ai")
        await modelMenu(panel)

        model.showSettings()
        await wait(0.8)
        if let window = model.settingsWindow { snapshot(window, "hub-settings"); window.close() }

        model.panel.open(.home, hold: true)
        await wait(0.3)
        model.openTeleprompter()
        await wait(0.8)
        check("Prompter button opens the teleprompter", prompter.isVisible && !panel.isVisible && !model.expanded)
        prompter.hide()
        await wait(0.8)
        check("dashboard returns after it", panel.isVisible)
        prompter.show()
        await wait(0.8)
        model.returnFromTeleprompter()
        await wait(1.2)
        check("back button returns to the open dashboard", !prompter.isVisible && panel.isVisible && model.expanded)
        model.panel.close()

        model.panel.teleprompter(isVisible: true)
        check("steps aside for the teleprompter", !panel.isVisible)
        model.panel.teleprompter(isVisible: false)
        await wait(0.3)
        check("returns afterwards", panel.isVisible && !model.expanded)
        model.clearShelf()
        model.settings.enabled = false
        await wait(0.2)
        check("dashboard can be turned off", !panel.isVisible)
    }

    private func snapshot(_ window: NSWindow, _ name: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
    }
}

/// Answers like a cloud model provider, in Claude's stream format or the chat-completions one.
private final class FakeChat: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "app.notchflow.fakechat")
    private var received: [String] = []
    var requests: [String] { queue.sync { received } }

    func start() async -> UInt16? {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: parameters) else { return nil }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(connection, Data())
        }
        listener.start(queue: queue)
        for _ in 0..<100 {
            if let port = listener.port?.rawValue, port > 0 { return port }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return nil
    }

    func stop() { listener?.cancel() }

    private func receive(_ connection: NWConnection, _ soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, _ in
            guard let self, let data else { return }
            let all = soFar + data
            let text = String(decoding: all, as: UTF8.self)
            // Wait for the whole request: the headers, then as many bytes as they announce.
            guard let head = text.range(of: "\r\n\r\n"),
                  let length = text[..<head.lowerBound].components(separatedBy: "\r\n")
                    .first(where: { $0.lowercased().hasPrefix("content-length:") })
                    .flatMap({ Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }),
                  text[head.upperBound...].utf8.count >= length else {
                if !done { self.receive(connection, all) }
                return
            }
            self.received.append(text)
            let headers = text[..<head.lowerBound].lowercased()
            let claude = text.hasPrefix("POST /v1/messages")
            var status = "200 OK", type = "text/event-stream", body: String
            if headers.contains("x-api-key: bad") || headers.contains("bearer bad") {
                status = "401 Unauthorized"; type = "application/json"
                body = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
            } else if headers.contains("x-api-key: decline") {
                body = """
                event: content_block_delta
                data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Half an"}}

                event: message_delta
                data: {"type":"message_delta","delta":{"stop_reason":"refusal"},"usage":{"output_tokens":2}}

                event: message_stop
                data: {"type":"message_stop"}


                """
            } else if claude {
                body = """
                event: message_start
                data: {"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[]}}

                event: content_block_start
                data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

                event: content_block_delta
                data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Not for the screen."}}

                event: content_block_start
                data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

                event: content_block_delta
                data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Paris is "}}

                event: content_block_delta
                data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"the capital."}}

                event: message_delta
                data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":12}}

                event: message_stop
                data: {"type":"message_stop"}


                """
            } else {
                body = """
                data: {"object":"chat.completion.chunk","choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}

                data: {"object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":"Paris is "}}]}

                data: {"object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":"the capital."}}]}

                data: {"object":"chat.completion.chunk","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}

                data: [DONE]


                """
            }
            let reply = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nConnection: close\r\n\r\n" + body
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

/// Just enough IMAP to exercise the client.
private final class FakeIMAP: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "app.notchflow.fakeimap")
    private var received: [String] = []
    var commands: [String] { queue.sync { received } }

    func start() async -> UInt16? {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: parameters) else { return nil }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.send(connection, "* OK ready\r\n")
            self.receive(connection)
        }
        listener.start(queue: queue)
        for _ in 0..<100 {
            if let port = listener.port?.rawValue, port > 0 { return port }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return nil
    }

    func stop() { listener?.cancel() }

    private func send(_ connection: NWConnection, _ text: String) {
        connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, _ in
            guard let self, let data else { return }
            for line in String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n") where !line.isEmpty {
                self.received.append(line)
                let tag = String(line.prefix { $0 != " " })
                if line.contains("LOGIN") {
                    self.send(connection, line.contains("\"good\"") ? "\(tag) OK\r\n" : "\(tag) NO bad credentials\r\n")
                } else if line.contains("SEARCH") {
                    self.send(connection, "* SEARCH 4 7\r\n\(tag) OK\r\n")
                } else if line.contains("FETCH") {
                    var reply = ""
                    for (n, uid, name) in [(1, 4, "Al"), (2, 7, "Bea")] {
                        let head = "From: \(name) <x@example.com>\r\nSubject: Hello\r\n\r\n"
                        reply += "* \(n) FETCH (UID \(uid) BODY[HEADER.FIELDS (FROM SUBJECT)] {\(head.utf8.count)}\r\n\(head))\r\n"
                    }
                    self.send(connection, reply + "\(tag) OK\r\n")
                } else {
                    self.send(connection, "\(tag) OK\r\n")
                }
            }
            if !done { self.receive(connection) }
        }
    }
}
