import AppKit
import Combine
import SwiftUI

enum HubTab: String, CaseIterable {
    case home, shelf, drop, assistant
}

/// The notch dashboard. Independent of the teleprompter; it only steps aside while that is on screen.
final class HubModel: ObservableObject {
    @Published var settings = HubSettings() { didSet { settingsChanged(from: oldValue) } }
    @Published var tab: HubTab = .home
    @Published var expanded = false
    @Published var shelf = Shelf() { didSet { savePinned(oldValue) } }
    @Published var selection: Set<String> = []
    @Published var dropped: [URL] = []
    @Published var message: String?
    @Published var shelfProblem: String?

    let testing: Bool
    let directory: URL
    let store: FileStore
    let awake = KeepAwake()
    let assistant = AssistantService()
    let weather = WeatherService()
    let music = MusicService()
    let claude: ClaudeService
    let mail: MailService
    let icons = FaviconStore()
    private(set) var panel: HubPanelController!
    private let prompter: Prompter
    var speechLanguage: String { prompter.speechLanguage }
    private let watcher = ScreenshotWatcher()
    private var expiry: Timer?
    private var mailTimer: Timer?
    private var observers: Set<AnyCancellable> = []
    private var statusItem: NSStatusItem?
    private var menuTarget: HubMenu?
    private var window: NSWindow?

    var shelfFolder: URL { directory.appendingPathComponent("Shelf", isDirectory: true) }

    init(directory: URL, prompter: Prompter, testing: Bool) {
        self.directory = directory
        self.prompter = prompter
        self.testing = testing
        store = FileStore(directory: directory)
        claude = ClaudeService(directory: directory)
        mail = MailService(testing: testing)
        if let saved = store.load("hub.json", decode: HubSettings.decode) { settings = saved }
        // The closed notch shows when it is listening.
        assistant.$listening.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.panel?.place() }
            .store(in: &observers)
        // Each screen may have its own height.
        $tab.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.panel?.place() }
            .store(in: &observers)
        prompter.$isVisible.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.panel?.teleprompter(isVisible: $0) }
            .store(in: &observers)
    }

    func start() {
        panel = HubPanelController(model: self)
        try? FileManager.default.createDirectory(at: shelfFolder, withIntermediateDirectories: true)
        restorePinned()
        buildStatusItem()
        applyEnabled()
    }

    func shutdown() {
        Task { @MainActor [assistant] in assistant.stop() }
        awake.stop()
        watcher.stop()
        for item in shelf.items where item.temporary && !item.pinned { try? FileManager.default.removeItem(atPath: item.path) }
    }

    /// Files you keep on the shelf come back after a restart; timed screenshots do not.
    private func savePinned(_ old: Shelf) {
        let pinned = shelf.items.filter(\.pinned)
        if pinned != old.items.filter(\.pinned) { try? store.save(pinned, as: "shelf.json") }
    }

    func restorePinned() {
        let saved = store.load("shelf.json") { try JSONDecoder().decode([ShelfItem].self, from: $0) } ?? []
        // Oldest first, since adding puts each at the front.
        for item in saved.reversed() where FileManager.default.fileExists(atPath: item.path) { shelf.add(item) }
        // Clipboard copies that were not kept have no one left to expire them.
        let kept = Set(shelf.items.map { URL(fileURLWithPath: $0.path).lastPathComponent })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: shelfFolder.path)) ?? [] where !kept.contains(name) {
            try? FileManager.default.removeItem(at: shelfFolder.appendingPathComponent(name))
        }
        if !shelf.items.isEmpty { startExpiry() }
    }

    private func settingsChanged(from old: HubSettings) {
        guard panel != nil, old != settings else { return }
        try? store.save(settings, as: "hub.json")
        DispatchQueue.main.async { [self] in
            if old.enabled != settings.enabled { applyEnabled() }
            if old.shelfEnabled != settings.shelfEnabled || old.shelfClipboard != settings.shelfClipboard { applyWatcher() }
            panel.place()
        }
    }

    private func applyEnabled() {
        statusItem?.isVisible = true
        applyWatcher()
        mailTimer?.invalidate()
        if settings.enabled {
            panel.show()
            if !testing {
                mailTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in self?.refreshMail() }
                refreshMail()
            }
        } else {
            panel.hide()
            awake.stop()
            Task { @MainActor [assistant] in assistant.stop() }
        }
    }

    /// The dashboard closes and steps aside while the teleprompter is on screen.
    func openTeleprompter() {
        panel.close()
        prompter.show()
    }

    /// Hides the teleprompter and opens the dashboard once it has gone.
    func returnFromTeleprompter() {
        guard settings.enabled else { return showSettings() }
        prompter.$isVisible.filter { !$0 }.first().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.panel.open(.home, hold: true) }
            }
            .store(in: &observers)
        prompter.hide()
    }

    // MARK: Refreshing

    /// Called when the dashboard opens; each source limits how often it really fetches.
    func refresh() {
        claude.reload()
        guard !testing else { return }
        weather.refresh(city: settings.weatherCity, fahrenheit: settings.fahrenheit)
        if settings.showMusic { music.refresh() }
        refreshMail()
    }

    func refreshMail() {
        guard !testing, !settings.gmailAddress.isEmpty else { return }
        mail.refresh(address: settings.gmailAddress)
    }

    // MARK: Shelf

    private func applyWatcher() {
        watcher.stop()
        shelfProblem = nil
        guard settings.enabled, settings.shelfEnabled, !testing else { return }
        watcher.onFile = { [weak self] in self?.addToShelf($0) }
        watcher.onClipboard = { [weak self] data in self?.addClipboard(data) }
        watcher.onProblem = { [weak self] in self?.shelfProblem = $0 }
        watcher.start(folder: ScreenshotWatcher.screenshotFolder, clipboard: settings.shelfClipboard)
    }

    func addToShelf(_ url: URL, pinned: Bool = false, temporary: Bool = false, now: Date = Date()) {
        guard shelf.add(ShelfItem(path: url.path, added: now, pinned: pinned, temporary: temporary)) else { return }
        startExpiry()
        panel.place()
    }

    private func addClipboard(_ png: Data) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH.mm.ss"
        let url = OutputName.unique("Clipboard \(formatter.string(from: Date()))", ext: "png", in: shelfFolder)
        if (try? png.write(to: url)) != nil { addToShelf(url, temporary: true) }
    }

    private func startExpiry() {
        guard expiry == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.expire(at: Date()) }
        RunLoop.main.add(timer, forMode: .common)
        expiry = timer
    }

    func expire(at now: Date) {
        // Never pull a thumbnail away while it is being dragged.
        guard panel?.draggingOut != true else { return }
        var next = shelf
        // Selected shots wait while you are choosing.
        let gone = next.expire(at: now, lifetime: settings.shelfSeconds, keeping: selection)
        // Files deleted or moved elsewhere leave the shelf too.
        for item in next.items where !FileManager.default.fileExists(atPath: item.path) { next.remove(item.path) }
        if next != shelf {
            shelf = next
            gone.forEach(discard)
            selection.formIntersection(next.items.map(\.path))
            panel?.place()
        }
        if shelf.items.isEmpty { expiry?.invalidate(); expiry = nil }
    }

    private func discard(_ item: ShelfItem) {
        // Only the app's own clipboard copies are deleted; the user's files never are.
        if item.temporary { try? FileManager.default.removeItem(atPath: item.path) }
    }

    func removeFromShelf(_ path: String) {
        if let item = shelf.remove(path) { discard(item) }
        selection.remove(path)
        panel.place()
    }

    /// The selected files in the order they were taken, which is the page order of a PDF.
    var selectedURLs: [URL] {
        shelf.items.reversed().map(\.path).filter(selection.contains).map { URL(fileURLWithPath: $0) }
    }

    func toggleSelection(_ path: String) {
        if selection.remove(path) == nil { selection.insert(path) }
    }

    var canMakePDF: Bool {
        let urls = selectedURLs
        return FileAction.combinePDF.applies(to: urls) || (urls.count == 1 && FileAction.toPDF.applies(to: urls))
    }

    func makePDF() {
        let urls = selectedURLs
        guard canMakePDF else { return flash("Select screenshots or PDFs first.") }
        run(urls.count > 1 ? .combinePDF : .toPDF, on: urls)
    }

    func clearShelf() { shelf.items.forEach { removeFromShelf($0.path) } }

    /// The clicked item, or the whole selection when it is part of it.
    func group(for path: String) -> [URL] {
        let paths = selection.contains(path) ? shelf.items.map(\.path).filter(selection.contains) : [path]
        return paths.map { URL(fileURLWithPath: $0) }
    }

    func copy(_ urls: [URL], to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        let items = urls.map { url -> NSPasteboardItem in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            // Chat fields often want the picture itself, not the file.
            if urls.count == 1, url.pathExtension.lowercased() == "png", let data = try? Data(contentsOf: url) {
                item.setData(data, forType: .png)
            }
            return item
        }
        pasteboard.writeObjects(items)
        flash(urls.count == 1 ? "Copied" : "Copied \(urls.count) files")
    }

    func flash(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.message == text { self?.message = nil }
        }
    }

    // MARK: File actions

    func run(_ action: FileAction, on urls: [URL]) {
        guard action.applies(to: urls) else { return flash("That action does not fit these files.") }
        if action == .hold {
            urls.forEach { addToShelf($0, pinned: true) }
            dropped = []
            tab = .shelf
            return
        }
        if action == .airdrop {
            NSApp.activate(ignoringOtherApps: true)
            NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
            return
        }
        message = "Working…"
        // Temporary clipboard shots expire, so their results go to Downloads instead.
        let fallback = urls.contains { $0.path.hasPrefix(shelfFolder.path) }
            ? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0] : nil
        FileActions.perform(action, on: urls, outputFolder: fallback) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let output):
                output.files.forEach { self.addToShelf($0) }
                if let text = output.clipboardText {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                self.dropped = []
                self.selection = []
                self.tab = .shelf
                self.flash(output.note)
            case .failure(let error):
                self.message = error.localizedDescription
            }
        }
    }

    /// Clicking an action asks for the files, for when there is nothing to drag.
    func chooseFiles(for action: FileAction?) {
        panel.close()   // it sits above ordinary windows
        NSApp.activate(ignoringOtherApps: true)
        let chooser = NSOpenPanel()
        chooser.allowsMultipleSelection = true
        chooser.canChooseDirectories = action == .zip || action == .airdrop
        chooser.message = action.map { "Choose files to use with \($0.title.name)" } ?? "Choose files"
        guard chooser.runModal() == .OK, !chooser.urls.isEmpty else { return }
        offer(chooser.urls, running: action)
    }

    /// Shows the files under Actions, and runs the action straight away if it fits them.
    func offer(_ urls: [URL], running action: FileAction? = nil) {
        panel.open(.drop, hold: true)
        dropped = urls
        guard let action else { return }
        if action.applies(to: urls) {
            run(action, on: urls)
        } else {
            flash("\(action.title.name) does not fit these files.")
        }
    }

    // MARK: Menu bar and settings

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "NotchFlow Dashboard")
        let menu = NSMenu()
        let target = HubMenu(self)
        for (title, action) in [("Open Dashboard", #selector(HubMenu.open)), ("Screenshot Shelf", #selector(HubMenu.shelf)),
                                ("Dashboard Settings…", #selector(HubMenu.settings))] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = target
            menu.addItem(entry)
        }
        item.menu = menu
        menuTarget = target
        statusItem = item
    }

    func showSettings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 680),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "Dashboard Settings"
            w.contentViewController = NSHostingController(rootView: HubSettingsView(model: self))
            w.setContentSize(NSSize(width: 620, height: 680))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    var settingsWindow: NSWindow? { window }
}

private final class HubMenu: NSObject {
    private unowned let model: HubModel
    init(_ model: HubModel) { self.model = model }
    @objc func open() { model.panel.open(.home, hold: true) }
    @objc func shelf() { model.panel.open(.shelf, hold: true) }
    @objc func settings() { model.showSettings() }
}
