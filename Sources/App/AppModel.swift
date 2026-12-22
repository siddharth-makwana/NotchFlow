import AppKit
import Combine
import ServiceManagement

enum Section: String, CaseIterable, Identifiable {
    case scripts, appearance, scrolling, voice, display, shortcuts, privacy, general, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .scripts: return "Scripts"
        case .appearance: return "Appearance"
        case .scrolling: return "Scrolling"
        case .voice: return "Voice Control"
        case .display: return "Display & Position"
        case .shortcuts: return "Keyboard Shortcuts"
        case .privacy: return "Privacy"
        case .general: return "General Settings"
        case .about: return "About"
        }
    }
    var icon: String {
        switch self {
        case .scripts: return "doc.text"
        case .appearance: return "textformat"
        case .scrolling: return "arrow.up.and.down.text.horizontal"
        case .voice: return "mic"
        case .display: return "display"
        case .shortcuts: return "keyboard"
        case .privacy: return "hand.raised"
        case .general: return "gearshape"
        case .about: return "info.circle"
        }
    }
}

/// Owns the library and settings and connects the other components.
final class AppModel: ObservableObject {
    static var defaultDirectory: URL {
        // Lets tests run the app without touching the real library.
        if let override = ProcessInfo.processInfo.environment["NOTCHFLOW_DATA_DIR"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchFlow", isDirectory: true)
    }

    @Published var library = Library() { didSet { libraryChanged(from: oldValue) } }
    @Published var settings = AppSettings() { didSet { settingsChanged(from: oldValue) } }
    @Published var section: Section = .scripts
    @Published var notice: String?
    @Published private(set) var failedShortcuts: Set<ShortcutAction> = []
    @Published var recordingShortcut = false { didSet { registerShortcuts() } }

    let store: FileStore
    let displays = DisplayManager()
    private(set) var prompter: Prompter!
    private(set) var overlay: OverlayController!
    let hotKeys = HotKeyCenter()
    var openMainWindow: (Section?) -> Void = { _ in }
    /// Set by the app delegate; the dashboard is a separate feature.
    var showDashboard: () -> Void = {}

    private var saveWork: DispatchWorkItem?
    private var reloadWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private var lockURL: URL { store.directory.appendingPathComponent("session.lock") }

    init(directory: URL) {
        store = FileStore(directory: directory)
        if let saved = store.load("settings.json", decode: SettingsCodec.decode) { settings = saved }
        if let saved = store.load("library.json", decode: { try JSONDecoder().decode(Library.self, from: $0) }) {
            library = saved
        }
        if library.scripts.isEmpty {
            let welcome = Script(title: "Welcome to NotchFlow", text: Self.welcomeText)
            library = Library(scripts: [welcome], activeID: welcome.id)
        }
        if library.activeID == nil || activeScript == nil { library.activeID = library.scripts.first?.id }
    }

    func start() {
        prompter = Prompter(model: self)
        overlay = OverlayController(model: self)
        started = true

        if FileManager.default.fileExists(atPath: lockURL.path) {
            notice = "NotchFlow did not close normally last time. Your scripts and reading position were restored."
        }
        try? Data().write(to: lockURL)

        applyAppearance()
        prompter.loadActiveScript()
        hotKeys.handler = { [weak self] in self?.perform($0) }
        registerShortcuts()

        displays.onChange = { [weak self] in
            self?.objectWillChange.send()
            self?.overlay.refresh()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.prompter.pause()
            self?.prompter.stopMicrophoneTest()
            self?.save()
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.displays.reload()
            self?.registerShortcuts()
        })
    }

    func shutdown() {
        prompter?.pause()
        prompter?.stopMicrophoneTest()
        save()
        try? FileManager.default.removeItem(at: lockURL)
    }

    // MARK: Persistence

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func save() {
        saveWork?.cancel()
        do {
            try store.save(library, as: "library.json")
            try store.save(settings, as: "settings.json")
        } catch {
            notice = "Could not save: \(error.localizedDescription)"
        }
    }

    // MARK: Change handling

    private func libraryChanged(from old: Library) {
        guard started else { return }
        scheduleSave()
        let before = old.scripts.first { $0.id == old.activeID }
        let after = activeScript
        if before?.id != after?.id {
            prompter.pause()
            // Reload after `library` has finished changing.
            DispatchQueue.main.async { [weak self] in self?.prompter.loadActiveScript() }
        } else if before?.text != after?.text || before?.language != after?.language {
            reloadWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.prompter.reloadText() }
            reloadWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }

    private func settingsChanged(from old: AppSettings) {
        guard started, old != settings else { return }
        scheduleSave()
        if old.appearance != settings.appearance { applyAppearance() }
        if old.hideDockIcon != settings.hideDockIcon {
            NSApp.setActivationPolicy(settings.hideDockIcon ? .accessory : .regular)
            DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
        }
        if old.shortcuts != settings.shortcuts || old.shortcutsOnlyWhenVisible != settings.shortcutsOnlyWhenVisible {
            DispatchQueue.main.async { [weak self] in self?.registerShortcuts() }
        }
        let pausesChanged = old.pauseDurations != settings.pauseDurations
        let voiceChanged = old.mode != settings.mode || old.microphoneID != settings.microphoneID
            || old.allowServerRecognition != settings.allowServerRecognition
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if pausesChanged { self.prompter.reloadText() }
            self.prompter.settingsDidChange(restartAudio: voiceChanged)
            self.overlay.refresh()
        }
    }

    private func applyAppearance() {
        switch settings.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Shortcuts

    func registerShortcuts() {
        guard started else { return }
        if recordingShortcut { hotKeys.unregisterAll(); return }
        let active = ShortcutAction.allCases.filter {
            !settings.shortcutsOnlyWhenVisible || !$0.requiresOverlay || prompter.isVisible
        }
        let failed = hotKeys.register(settings.shortcuts, actions: active)
        // Keep earlier failures for actions that are not registered at the moment.
        failedShortcuts = failed.union(failedShortcuts.subtracting(active))
    }

    func perform(_ action: ShortcutAction) {
        switch action {
        case .playPause: prompter.toggle()
        case .showHide: prompter.toggleVisibility()
        case .restart: prompter.restart()
        case .faster: settings.wpm = min(300, settings.wpm + 10)
        case .slower: settings.wpm = max(60, settings.wpm - 10)
        case .backward: prompter.skip(words: -8)
        case .forward: prompter.skip(words: 8)
        }
    }

    // MARK: Scripts

    var activeScript: Script? { library.scripts.first { $0.id == library.activeID } }

    func update(_ id: UUID, _ change: (inout Script) -> Void) {
        guard let i = library.scripts.firstIndex(where: { $0.id == id }) else { return }
        var script = library.scripts[i]
        change(&script)
        if script != library.scripts[i] {
            if script.text != library.scripts[i].text || script.title != library.scripts[i].title {
                script.modified = Date()
            }
            library.scripts[i] = script
        }
    }

    func activate(_ id: UUID) {
        guard library.scripts.contains(where: { $0.id == id }) else { return }
        if library.activeID != id { library.activeID = id }
        update(id) { $0.lastOpened = Date() }
    }

    func newScript(title: String = "Untitled", text: String = "") {
        let script = Script(title: library.uniqueTitle(title), text: text, language: settings.defaultLanguage)
        var next = library
        next.scripts.insert(script, at: 0)
        next.activeID = script.id
        library = next
    }

    func duplicate(_ id: UUID) {
        guard let source = library.scripts.first(where: { $0.id == id }) else { return }
        let copy = Script(title: library.uniqueTitle(source.title + " copy"), text: source.text, language: source.language)
        var next = library
        next.scripts.insert(copy, at: 0)
        next.activeID = copy.id
        library = next
    }

    func delete(_ id: UUID) {
        var next = library
        next.scripts.removeAll { $0.id == id }
        if next.scripts.isEmpty { next.scripts = [Script(title: "Untitled", language: settings.defaultLanguage)] }
        if next.activeID == id { next.activeID = next.scripts.first?.id }
        library = next
    }

    func importFiles(_ urls: [URL]) {
        var errors: [String] = []
        for url in urls {
            do {
                let text = try DocumentIO.read(url)
                newScript(title: url.deletingPathExtension().lastPathComponent, text: text)
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !errors.isEmpty { notice = errors.joined(separator: "\n") }
    }

    func importWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = DocumentIO.importTypes
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    func exportWithPanel(_ script: Script, format: ExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        panel.nameFieldStringValue = script.title.replacingOccurrences(of: "/", with: "-") + "." + format.rawValue
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try DocumentIO.write(script.text, to: url, format: format) }
        catch { notice = "Export failed: \(error.localizedDescription)" }
    }

    // MARK: Display profile

    var displayProfile: DisplayProfile {
        get { settings.displayProfiles[displays.target(settings.displayID)?.id ?? ""] ?? DisplayProfile() }
        set {
            guard let id = displays.target(settings.displayID)?.id else { return }
            if settings.displayProfiles[id] != newValue { settings.displayProfiles[id] = newValue }
        }
    }

    // MARK: Profiles

    func apply(_ profile: ReadingProfile) {
        var next = settings
        next.look = profile.look
        next.wpm = profile.wpm
        next.mode = profile.mode
        next.countdown = profile.countdown
        next.privateMode = profile.privateMode
        settings = next
        var display = displayProfile
        display.width = profile.width
        display.height = 0
        displayProfile = display
    }

    func saveProfile(named name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return }
        let profile = ReadingProfile(name: clean, look: settings.look, wpm: settings.wpm, mode: settings.mode,
                                     countdown: settings.countdown, privateMode: settings.privateMode,
                                     width: displayProfile.width)
        settings.profiles.removeAll { $0.name == clean }
        settings.profiles.append(profile)
    }

    // MARK: Login item

    var launchesAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    var loginNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            notice = "Could not change the login item: \(error.localizedDescription)"
        }
        objectWillChange.send()
    }

    static let welcomeText = """
    Welcome to NotchFlow. [Short Pause] Your script sits right under the camera, so you can look at your audience while you read.

    [Pause]

    Press Command Shift P to start or pause. [Short Pause] Scroll with two fingers over the text to move by hand.

    Choose Voice Control to make the script wait for you, or follow your words as you speak.

    [Long Pause]

    नमस्ते! आप हिंदी में भी स्क्रिप्ट लिख सकते हैं।
    """
}
