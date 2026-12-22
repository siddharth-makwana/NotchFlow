import AppKit
import Carbon.HIToolbox

/// `NotchFlow --selftest <dir>` exercises the running app against a throwaway data folder,
/// writes results.txt and view snapshots, then quits. No permissions are requested.
final class SelfTest {
    private let model: AppModel
    private let output: URL
    private unowned let delegate: AppDelegate
    private var lines: [String] = []
    private var failures = 0

    init(model: AppModel, output: URL, delegate: AppDelegate) {
        self.model = model
        self.output = output
        self.delegate = delegate
    }

    private func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        lines.append("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func run() {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        Task { @MainActor in
            await exercise()
            model.prompter.hide()
            await wait(0.6)
            await HubSelfTest(model: delegate.hub, prompter: model.prompter, output: output) { [self] in check($0, $1, $2) }.run()
            delegate.hub.shutdown()
            lines.append("")
            lines.append(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
            try? lines.joined(separator: "\n").write(to: output.appendingPathComponent("results.txt"),
                                                     atomically: true, encoding: .utf8)
            model.shutdown()
            exit(failures == 0 ? 0 : 1)
        }
    }

    @MainActor private func exercise() async {
        let prompter = model.prompter!
        let overlay = model.overlay!
        model.settings.onboarded = true
        model.settings.countdown = 0
        model.settings.privateMode = false

        // Notch geometry and overlay window.
        let display = model.displays.target("")!
        prompter.show()
        await wait(1)
        let panel = overlay.panel
        check("Display detected", true, "\(display.name) \(Int(display.geometry.frame.width))x\(Int(display.geometry.frame.height))")
        if let notch = display.geometry.notch {
            check("Notch detected", notch.width > 50 && notch.height > 10, "\(Int(notch.width))x\(Int(notch.height)) pt")
            check("Overlay centred on notch", abs(panel.frame.midX - notch.midX) <= 1, "offset \(panel.frame.midX - notch.midX) pt")
        } else {
            lines.append("SKIP  No notched display attached")
        }
        check("Overlay top edge at screen top", panel.frame.maxY == display.geometry.frame.maxY, "\(panel.frame)")
        check("Overlay visible and expanded", panel.isVisible && prompter.expanded)
        check("Overlay above menu bar level", panel.level.rawValue > NSWindow.Level.mainMenu.rawValue)
        check("Overlay never takes keyboard focus", !panel.canBecomeKey && NSApp.keyWindow !== panel)
        check("Overlay joins all Spaces and full screen",
              panel.collectionBehavior.contains(.canJoinAllSpaces) && panel.collectionBehavior.contains(.fullScreenAuxiliary))
        check("Text is clipped to its own area", overlay.textView.clipsToBounds
              && panel.contentView!.bounds.contains(overlay.textView.convert(overlay.textView.bounds, to: panel.contentView)))
        snapshot(panel.contentView!, "overlay-idle")

        // Automatic scrolling, pause, resume position.
        model.settings.mode = .automatic
        model.settings.wpm = 200
        await wait(0.2)
        prompter.restart()
        prompter.play()
        await wait(3)
        let moved = prompter.engine.progress
        check("Automatic scrolling advances", moved > 5 && moved < 12, String(format: "%.1f words in 3 s at 200 wpm", moved))
        snapshot(panel.contentView!, "overlay-playing")
        prompter.hovering = true
        await wait(0.4)
        snapshot(panel.contentView!, "overlay-hover")
        prompter.hovering = false
        prompter.pause()
        let held = prompter.engine.progress
        await wait(0.8)
        check("Pause holds position", prompter.engine.progress == held)
        check("Frame clock stops when paused", !overlay.textView.isClockRunning)
        check("Reading position saved on the script", abs((model.activeScript?.position ?? -1) - held) < 0.01)

        prompter.scrub(points: 60)
        check("Manual scroll moves forward", prompter.engine.progress > held)
        prompter.restart()
        check("Restart returns to the beginning", prompter.engine.progress == 0)

        // Shortcuts: registration with the system, then dispatch through the Carbon handler.
        check("All default hot keys registered while visible", model.hotKeys.registered.count == 7 && model.failedShortcuts.isEmpty,
              "\(model.hotKeys.registered.count) of 7")
        let wpm = model.settings.wpm
        sendHotKey(.faster)
        await wait(0.3)
        check("Hot key event reaches its action", model.settings.wpm == wpm + 10)
        prompter.hide()
        await wait(1)
        check("Overlay hides after collapse animation", !panel.isVisible)
        check("Only start and show/hide stay registered when hidden", model.hotKeys.registered.count == 2)

        // Placements, privacy flag, fallback for a missing display.
        prompter.show()
        var allInside = true
        for placement in Placement.allCases {
            model.displayProfile.placement = placement
            await wait(0.1)
            allInside = allInside && display.geometry.frame.contains(panel.frame)
        }
        check("Every placement stays on screen", allInside)
        model.displayProfile.placement = .floating
        await wait(0.2)
        let before = panel.frame
        overlay.resize(from: before, by: .zero)
        check("A zero-size resize leaves the window unchanged", panel.frame == before, "\(before) → \(panel.frame)")
        overlay.resize(from: before, by: CGSize(width: 80, height: -40))
        check("Floating window resizes from its corner", panel.frame.width == before.width + 80

              && panel.frame.height == before.height + 40 && panel.frame.maxY == before.maxY, "\(panel.frame)")
        // Bottom edge: height changes, top stays.
        model.displayProfile.placement = .notch
        model.displayProfile.height = 0
        overlay.refresh()
        let tall = panel.frame
        overlay.resizeHeight(from: tall, by: -80)
        let grown = panel.frame
        overlay.resizeHeight(from: grown, by: 110)
        check("Bottom edge resizes height under the notch",
              grown.height - tall.height == 80 && panel.frame.height == grown.height - 110
              && grown.maxY == tall.maxY && panel.frame.maxY == tall.maxY && panel.frame.width == tall.width,
              "\(Int(tall.height)) → \(Int(grown.height)) → \(Int(panel.frame.height))")
        overlay.resetHeight()
        check("Height resets to automatic", panel.frame.height == tall.height)
        model.displayProfile = DisplayProfile()
        model.settings.privateMode = true
        await wait(0.2)
        check("Private mode sets sharingType none", panel.sharingType == .none)
        model.settings.privateMode = false
        model.settings.displayID = "not-connected"
        await wait(0.2)
        check("Missing display falls back to an attached one", model.displays.target(model.settings.displayID)?.id == display.id)
        model.settings.displayID = ""

        // Editing, themes and the other placements, as seen by the overlay.
        let id = model.library.activeID!
        let original = model.activeScript!.text
        model.update(id) { $0.text = original + " Edited just now." }
        await wait(0.8)
        check("Editing a script updates the prompter", prompter.document.text.hasSuffix("Edited just now."))
        model.update(id) { $0.text = original }
        Theme.builtIn.first { $0.name == "Light" }!.apply(to: &model.settings.look)
        await wait(0.5)
        snapshot(panel.contentView!, "overlay-theme-light")
        model.settings.look = Look()
        for placement in [Placement.floating, .bottomCenter] {
            model.displayProfile.placement = placement
            await wait(0.6)
            snapshot(panel.contentView!, "overlay-\(placement.rawValue)")
        }
        model.displayProfile = DisplayProfile()
        await wait(0.3)

        // Documents.
        let sample = "Hello world.\n\n[Pause]\n\nनमस्ते दुनिया।"
        for format in ExportFormat.allCases {
            let url = output.appendingPathComponent("roundtrip.\(format.rawValue)")
            do {
                try DocumentIO.write(sample, to: url, format: format)
                let back = try DocumentIO.read(url)
                let same = ScriptDocument.parse(back).words.map(\.normalized) == ScriptDocument.parse(sample).words.map(\.normalized)
                check("Export and import \(format.rawValue)", same)
            } catch {
                check("Export and import \(format.rawValue)", false, error.localizedDescription)
            }
        }
        let pdfURL = output.appendingPathComponent("import.pdf")
        let page = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        page.string = "Portable document import check"
        try? page.dataWithPDF(inside: page.bounds).write(to: pdfURL)
        let pdfText = (try? DocumentIO.read(pdfURL)) ?? ""
        check("Import PDF", pdfText.contains("Portable document"))

        let count = model.library.scripts.count
        model.newScript(title: "Check", text: "one two three")
        let created = model.library.activeID!
        model.duplicate(created)
        check("Create and duplicate scripts", model.library.scripts.count == count + 2)
        model.delete(model.library.activeID!)
        model.delete(created)
        check("Delete scripts", model.library.scripts.count == count)

        // Persistence across a fresh model reading the same folder.
        model.settings.wpm = 175
        model.settings.look.fontSize = 27
        model.save()
        let reread = AppModel(directory: model.store.directory)
        check("Settings and library persist", reread.settings.wpm == 175 && reread.settings.look.fontSize == 27
              && reread.library == model.library)
        model.settings.look = Look()

        // Long script performance.
        let long = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 2200)
        var started = Date()
        model.newScript(title: "Long", text: long)
        await wait(0.6)
        prompter.show()
        overlay.panel.contentView?.layoutSubtreeIfNeeded()
        check("20,000-word script loads", prompter.document.wordCount == 19_800,
              String(format: "%.2f s including 0.6 s settle", Date().timeIntervalSince(started)))
        started = Date()
        prompter.seek(to: 15_000)
        prompter.play()
        let cpuBefore = cpuSeconds()
        await wait(5)
        let cpu = (cpuSeconds() - cpuBefore) / 5 * 100
        check("Scrolling a long script stays light", cpu < 40, String(format: "%.1f%% of one core", cpu))
        prompter.pause()
        await wait(1)
        let idleBefore = cpuSeconds()
        await wait(4)
        let idle = (cpuSeconds() - idleBefore) / 4 * 100
        check("Idle CPU", idle < 3, String(format: "%.2f%% of one core", idle))
        var usage = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
            }
        }
        let megabytes = Double(usage.phys_footprint) / 1_048_576
        check("Memory footprint", megabytes < 300, String(format: "%.0f MB with the long script", megabytes))
        model.delete(model.library.activeID!)
        await wait(0.5)

        // Snapshots of each settings pane in light and dark.
        delegate.showMainWindow(.scripts)
        for appearance in [AppAppearance.light, .dark] {
            model.settings.appearance = appearance
            for section in Section.allCases {
                model.section = section
                await wait(0.5)
                if let view = delegate.mainWindow?.contentView?.superview {
                    snapshot(view, "window-\(appearance.rawValue)-\(section.rawValue)")
                }
            }
        }
        check("All settings panes open in light and dark", delegate.mainWindow?.isVisible == true,
              "window \(delegate.mainWindow != nil), visible \(delegate.mainWindow?.isVisible ?? false), app hidden \(NSApp.isHidden), occluded \(!NSApp.occlusionState.contains(.visible)), mini \(delegate.mainWindow?.isMiniaturized ?? false)")
    }

    private func sendHotKey(_ action: ShortcutAction) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        var id = EventHotKeyID(signature: 0x4E544346, id: UInt32(ShortcutAction.allCases.firstIndex(of: action)!))
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
    }

    private func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    @MainActor private func snapshot(_ view: NSView, _ name: String) {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?
            .write(to: output.appendingPathComponent("\(name).png"))
    }
}
