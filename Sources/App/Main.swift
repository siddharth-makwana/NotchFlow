import AppKit
import SwiftUI

@main
enum NotchFlowMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private(set) var model: AppModel!
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private(set) var hub: HubModel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        let selfTest = arguments.firstIndex(of: "--selftest").flatMap {
            arguments.count > $0 + 1 ? URL(fileURLWithPath: arguments[$0 + 1]) : nil
        }
        // A second copy would fight over the files and hot keys.
        if selfTest == nil, let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first(where: { $0 != .current }) {
            other.activate()
            exit(0)
        }

        model = AppModel(directory: selfTest?.appendingPathComponent("data") ?? AppModel.defaultDirectory)
        model.openMainWindow = { [weak self] section in self?.showMainWindow(section) }
        model.start()

        // NotchFlow lives in the notch: no Dock icon and no window of its own at launch.
        NSApp.setActivationPolicy(.accessory)
        buildMainMenu()
        buildStatusItem()

        // The dashboard is a separate feature: its own files, menu bar icon and settings window.
        hub = HubModel(directory: model.store.directory, prompter: model.prompter, testing: selfTest != nil)
        hub.openScripts = { [weak self] in self?.showMainWindow(.scripts) }
        hub.onEnabledChange = { [weak self] in self?.updateStatusItem() }
        hub.start()
        updateStatusItem()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.updateStatusItem() }
        model.showDashboard = { [weak self] in self?.hub.returnFromTeleprompter() }

        if let selfTest {
            SelfTest(model: model, output: selfTest, delegate: self).run()
            return
        }
        openAtLoginFromNowOn()
        if !model.settings.onboarded || !notchIsUsable { showMainWindow(nil) }
    }

    private var notchIsUsable: Bool {
        hub.settings.enabled && NSScreen.screens.contains { $0.safeAreaInsets.top > 0 }
    }

    /// The menu bar icon is only a way in when the notch cannot be one.
    private func updateStatusItem() { statusItem?.isVisible = !notchIsUsable }

    /// Turned on once for an installed copy; after that the switch in Dashboard Settings decides.
    private func openAtLoginFromNowOn() {
        guard !hub.settings.loginItemSet, Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        model.setLaunchAtLogin(true)
        hub.settings.loginItemSet = true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if notchIsUsable && model.settings.onboarded && !model.prompter.isVisible {
            hub.panel.open(.home, hold: true)
        } else {
            showMainWindow(nil)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hub?.shutdown()
        model?.shutdown()
    }

    var mainWindow: NSWindow? { window }

    func showMainWindow(_ section: Section?) {
        if let section { model.section = section }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "NotchFlow"
            w.contentViewController = NSHostingController(
                rootView: MainView().environmentObject(model).environmentObject(model.prompter))
            w.setContentSize(NSSize(width: 1040, height: 700))
            w.contentMinSize = NSSize(width: 860, height: 560)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("NotchFlowMain")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.prompter.stopMicrophoneTest()
        model.save()
        // Give back the memory of the editor and settings until they are wanted again.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isVisible == false, self.window?.isMiniaturized == false else { return }
            self.window?.contentViewController = nil
            self.window = nil
        }
    }

    // MARK: Menus

    private func buildMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        let app = submenu("NotchFlow")
        app.addItem(withTitle: "About NotchFlow", action: #selector(openAbout), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide NotchFlow", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit NotchFlow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu("File")
        file.addItem(withTitle: "New Script", action: #selector(newScript), keyEquivalent: "n").target = self
        file.addItem(withTitle: "Import…", action: #selector(importScript), keyEquivalent: "o").target = self
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = submenu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let find = edit.addItem(withTitle: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f")
        find.tag = Int(NSFindPanelAction.showFindPanel.rawValue)

        let windowMenu = submenu("Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = main
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "NotchFlow")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let prompter = model.prompter!
        func add(_ title: String, _ action: Selector?, to target: NSMenu = menu,
                 value: Any? = nil, on: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = on ? .on : .off
            target.addItem(item)
        }
        func sub(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let child = NSMenu()
            item.submenu = child
            menu.addItem(item)
            return child
        }

        add(prompter.isPlaying ? "Pause" : "Start", #selector(togglePlay))
        add(prompter.isVisible ? "Hide Teleprompter" : "Show Teleprompter", #selector(toggleShow))
        add("Restart", #selector(restart))
        menu.addItem(.separator())

        let scripts = sub("Script")
        for script in model.library.scripts {
            add(script.title, #selector(chooseScript(_:)), to: scripts, value: script.id,
                on: script.id == model.library.activeID)
        }
        let speed = sub("Speed (\(Int(model.settings.wpm)) wpm)")
        add("Faster", #selector(faster), to: speed)
        add("Slower", #selector(slower), to: speed)
        speed.addItem(.separator())
        for wpm in [100, 120, 140, 160, 180] {
            add("\(wpm) wpm", #selector(setSpeed(_:)), to: speed, value: wpm, on: Int(model.settings.wpm) == wpm)
        }
        add("Voice Activation", #selector(toggleVoice), on: model.settings.mode != .automatic)
        let displays = sub("Display")
        add("Automatic", #selector(chooseDisplay(_:)), to: displays, value: "", on: model.settings.displayID.isEmpty)
        for display in model.displays.displays {
            add(display.name, #selector(chooseDisplay(_:)), to: displays, value: display.id,
                on: model.settings.displayID == display.id)
        }
        add("Private Presenter Notes", #selector(togglePrivate), on: model.settings.privateMode)
        menu.addItem(.separator())
        add("Dashboard Settings…", #selector(openDashboardSettings))
        add("Open NotchFlow…", #selector(openMain))
        add("Settings…", #selector(openSettings))
        menu.addItem(.separator())
        add("Quit NotchFlow", #selector(quit))
    }

    @objc private func togglePlay() { model.prompter.toggle() }
    @objc private func toggleShow() { model.prompter.toggleVisibility() }
    @objc private func restart() { model.prompter.restart() }
    @objc private func faster() { model.perform(.faster) }
    @objc private func slower() { model.perform(.slower) }
    @objc private func setSpeed(_ item: NSMenuItem) { model.settings.wpm = Double(item.representedObject as? Int ?? 140) }
    @objc private func chooseScript(_ item: NSMenuItem) { (item.representedObject as? UUID).map(model.activate) }
    @objc private func chooseDisplay(_ item: NSMenuItem) { model.settings.displayID = item.representedObject as? String ?? "" }
    @objc private func toggleVoice() { model.settings.mode = model.settings.mode == .automatic ? .voice : .automatic }
    @objc private func togglePrivate() { model.settings.privateMode.toggle() }
    @objc private func openMain() { showMainWindow(nil) }
    @objc private func openDashboardSettings() { hub.showSettings() }
    @objc private func openSettings() { showMainWindow(.appearance) }
    @objc private func openAbout() { showMainWindow(.about) }
    @objc private func newScript() { model.newScript(); showMainWindow(.scripts) }
    @objc private func importScript() { showMainWindow(.scripts); model.importWithPanel() }
    @objc private func quit() { NSApp.terminate(nil) }
}
