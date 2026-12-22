import SwiftUI
import Speech

enum SFSpeechLocales {
    static let identifiers = SFSpeechRecognizer.supportedLocales()
        .map { $0.identifier.replacingOccurrences(of: "_", with: "-") }.sorted()
}

struct ScrollingView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            SwiftUI.Section("Mode") {
                Picker("Scrolling mode", selection: $model.settings.mode) {
                    ForEach(ScrollMode.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Text(explanation).foregroundStyle(.secondary)
                ValueSlider(title: "Speed", value: $model.settings.wpm, range: 60...300, step: 5) { "\(Int($0)) wpm" }
                Toggle("Adapt speed to my measured pace (speech following)", isOn: $model.settings.adaptSpeed)
                Stepper("Countdown: \(model.settings.countdown == 0 ? "off" : "\(model.settings.countdown) s")",
                        value: $model.settings.countdown, in: 0...10)
            }
            SwiftUI.Section("Pause markers") {
                ValueSlider(title: "[Short Pause]", value: $model.settings.shortPause, range: 0.5...5, step: 0.5) { String(format: "%.1f s", $0) }
                ValueSlider(title: "[Pause]", value: $model.settings.normalPause, range: 0.5...10, step: 0.5) { String(format: "%.1f s", $0) }
                ValueSlider(title: "[Long Pause]", value: $model.settings.longPause, range: 1...20, step: 0.5) { String(format: "%.1f s", $0) }
                Text("You can also write [Pause 6]. Other text in brackets is shown dimmed and not counted. Speech following ignores pause timings because it follows you.")
                    .foregroundStyle(.secondary)
            }
            SwiftUI.Section("Presentation") {
                Toggle("Mirror text (for beam-splitter glass)", isOn: $model.settings.mirror)
                Toggle("Show progress, speed and remaining time", isOn: $model.settings.showProgress)
                Toggle("Distraction-free (no status line or hover buttons)", isOn: $model.settings.distractionFree)
                Toggle("Collapse into the notch when the script finishes", isOn: $model.settings.collapseWhenStopped)
            }
        }
        .formStyle(.grouped)
    }

    private var explanation: String {
        switch model.settings.mode {
        case .automatic: return "Scrolls continuously at the chosen speed."
        case .voice: return "Scrolls at the chosen speed while you speak and waits when you are silent. Uses the microphone."
        case .follow: return "Recognises your words and moves to where you are reading. Uses the microphone and speech recognition."
        }
    }
}

struct VoiceView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prompter: Prompter
    @State private var devices = SpeechInput.microphones

    var body: some View {
        Form {
            SwiftUI.Section("Microphone") {
                Picker("Input", selection: $model.settings.microphoneID) {
                    Text("System default").tag("")
                    ForEach(devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                    if !model.settings.microphoneID.isEmpty && !devices.contains(where: { $0.uniqueID == model.settings.microphoneID }) {
                        Text("Disconnected device (using default)").tag(model.settings.microphoneID)
                    }
                }
                ValueSlider(title: "Sensitivity", value: $model.settings.sensitivity, range: 0...1, step: 0.05) { "\(Int($0 * 100))%" }
                ValueSlider(title: "Silence before pausing", value: $model.settings.silenceDuration, range: 0.3...3, step: 0.1) { String(format: "%.1f s", $0) }
                HStack {
                    Button(prompter.testingMicrophone ? "Stop Test" : "Test Microphone") {
                        prompter.testingMicrophone ? prompter.stopMicrophoneTest() : prompter.startMicrophoneTest()
                    }
                    if prompter.testingMicrophone {
                        ProgressView(value: max(0, min(1, (prompter.level + 70) / 70)))
                            .accessibilityLabel("Input level")
                        Text(prompter.speaking ? "Speech" : "Silence")
                            .foregroundStyle(prompter.speaking ? .green : .secondary).frame(width: 60)
                    }
                }
            }
            SwiftUI.Section("Recognition") {
                LabeledContent("Script language", value: Languages.name(model.activeScript?.language ?? "en-US"))
                LabeledContent("On-device recognition") {
                    Text(SpeechInput.supportsOnDevice(model.activeScript?.language ?? "en-US")
                         ? "Available, used automatically" : "Not available for this language")
                }
                Toggle("Allow Apple server recognition when on-device is unavailable", isOn: $model.settings.allowServerRecognition)
                Text("When this is on and a language has no on-device model, your audio is sent to Apple. It is off by default.")
                    .foregroundStyle(.secondary)
                if !prompter.recognisedText.isEmpty { LabeledContent("Heard", value: prompter.recognisedText) }
            }
            SwiftUI.Section("Permissions") {
                LabeledContent("Microphone", value: status(AVCaptureDevice.authorizationStatus(for: .audio).rawValue))
                LabeledContent("Speech recognition", value: status(SFSpeechRecognizer.authorizationStatus() == .authorized ? 3
                                                                   : SFSpeechRecognizer.authorizationStatus() == .notDetermined ? 0 : 2))
                HStack {
                    Button("Open Microphone Settings") { open("Privacy_Microphone") }
                    Button("Open Speech Settings") { open("Privacy_SpeechRecognition") }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in devices = SpeechInput.microphones }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in devices = SpeechInput.microphones }
        .onDisappear { prompter.stopMicrophoneTest() }
    }

    private func status(_ raw: Int) -> String {
        raw == 3 ? "Allowed" : raw == 0 ? "Not asked yet" : "Not allowed"
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }
}

struct DisplayView: View {
    @EnvironmentObject var model: AppModel

    private func bind<T>(_ path: WritableKeyPath<DisplayProfile, T>) -> Binding<T> {
        Binding(get: { model.displayProfile[keyPath: path] }, set: { model.displayProfile[keyPath: path] = $0 })
    }

    var body: some View {
        let profile = model.displayProfile
        let display = model.displays.target(model.settings.displayID)
        Form {
            SwiftUI.Section("Display") {
                Picker("Show on", selection: $model.settings.displayID) {
                    Text("Automatic (notched display first)").tag("")
                    ForEach(model.displays.displays) { d in
                        Text("\(d.name) — \(Int(d.geometry.frame.width))×\(Int(d.geometry.frame.height))\(d.hasNotch ? ", notch" : "")").tag(d.id)
                    }
                    if !model.settings.displayID.isEmpty && !model.displays.displays.contains(where: { $0.id == model.settings.displayID }) {
                        Text("Disconnected display").tag(model.settings.displayID)
                    }
                }
                Text("Position and size are remembered separately for each display.").foregroundStyle(.secondary)
                Toggle("Show on all Spaces and over full-screen apps", isOn: $model.settings.showOnAllSpaces)
            }
            SwiftUI.Section("Position") {
                Picker("Placement", selection: bind(\.placement)) {
                    ForEach(Placement.allCases) { Text($0.title).tag($0) }
                }
                if profile.placement == .notch && display?.hasNotch == false {
                    Text("This display has no notch, so the prompter hangs from the top centre.").foregroundStyle(.secondary)
                }
                ValueSlider(title: "Width", value: bind(\.width), range: 240...1400, step: 10) { "\(Int($0)) pt" }
                ValueSlider(title: "Height", value: bind(\.height), range: 0...700, step: 10) { $0 == 0 ? "Auto" : "\(Int($0)) pt" }
                if profile.placement != .notch && profile.placement != .floating {
                    ValueSlider(title: "Horizontal offset", value: bind(\.offsetX), range: -700...700, step: 5) { "\(Int($0)) pt" }
                    ValueSlider(title: "Vertical offset (down)", value: bind(\.offsetY), range: -700...700, step: 5) { "\(Int($0)) pt" }
                }
                if profile.placement == .floating {
                    Toggle("Lock position and size", isOn: bind(\.locked))
                    Text("Drag the prompter to move it. Drag its lower-right corner to resize.").foregroundStyle(.secondary)
                }
                Button("Reset to Default") { model.displayProfile = DisplayProfile() }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.prompter.show() }
    }
}

struct ShortcutsView: View {
    @EnvironmentObject var model: AppModel
    @State private var recording: ShortcutAction?
    @State private var monitor: Any?
    @State private var problem: String?

    var body: some View {
        Form {
            SwiftUI.Section("Global shortcuts") {
                ForEach(ShortcutAction.allCases) { action in
                    LabeledContent {
                        if model.failedShortcuts.contains(action) {
                            Label("In use by another app", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        Button(recording == action ? "Press keys… (Esc cancels)" : model.settings.shortcuts[action.rawValue]?.display ?? "None") {
                            start(action)
                        }
                        .frame(minWidth: 90)
                        .accessibilityLabel("Change shortcut for \(action.title)")
                        Button { model.settings.shortcuts[action.rawValue] = nil } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Remove shortcut")
                    } label: { Text(action.title) }
                }
                if let problem { Text(problem).foregroundStyle(.orange) }
                Button("Restore Defaults") { model.settings.shortcuts = Shortcut.defaults; problem = nil }
            }
            SwiftUI.Section {
                Toggle("Capture playback shortcuts only while the prompter is visible", isOn: $model.settings.shortcutsOnlyWhenVisible)
                Text("A global shortcut takes those keys away from other apps. For example ⇧⌘← normally selects text, and ⇧⌘P opens the command palette in some editors. Start and Show/Hide are always active.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onDisappear { finish() }
    }

    private func start(_ action: ShortcutAction) {
        finish()
        recording = action
        problem = nil
        model.recordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { finish(); return nil }
            record(event, for: action)
            return nil
        }
    }

    private func record(_ event: NSEvent, for action: ShortcutAction) {
        var modifiers: UInt32 = 0
        if event.modifierFlags.contains(.command) { modifiers |= Shortcut.command }
        if event.modifierFlags.contains(.shift) { modifiers |= Shortcut.shift }
        if event.modifierFlags.contains(.option) { modifiers |= Shortcut.option }
        if event.modifierFlags.contains(.control) { modifiers |= Shortcut.control }
        let names: [UInt16: String] = [123: "←", 124: "→", 125: "↓", 126: "↑", 49: "Space", 36: "↩", 48: "⇥",
                                       51: "⌫", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
                                       122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
                                       98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        let label = names[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "Key \(event.keyCode)"
        let shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, label: label)
        if !shortcut.isValidGlobal {
            problem = "Include ⌘, ⌃ or ⌥ so ordinary typing is not captured."
        } else if let other = Shortcut.conflict(shortcut, for: action, in: model.settings.shortcuts) {
            problem = "\(shortcut.display) is already used by “\(other.title)”."
        } else if HotKeyCenter.systemUses(shortcut) {
            problem = "\(shortcut.display) is used by macOS. Choose another."
        } else {
            model.settings.shortcuts[action.rawValue] = shortcut
            problem = nil
        }
        finish()
    }

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        if model.recordingShortcut { model.recordingShortcut = false }
    }
}

struct PrivacyView: View {
    @EnvironmentObject var model: AppModel
    @State private var result: CaptureTest.Result?
    @State private var error: String?
    @State private var running = false

    var body: some View {
        Form {
            SwiftUI.Section("Private presenter notes") {
                Toggle("Ask macOS to leave the prompter out of screen captures", isOn: $model.settings.privateMode)
                Label("This is a request, not a guarantee. On recent versions of macOS, capture through ScreenCaptureKit can include the prompter anyway. That covers many versions of Zoom, Google Meet, Microsoft Teams, OBS, QuickTime and the built-in screen recorder.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Text("The dependable method: share a single app window instead of your whole screen, or share a display that the prompter is not on. Always check with the other side or a test recording first.")
            }
            SwiftUI.Section("Check what a capture sees") {
                Text("Takes a real screenshot of the area around the prompter. Needs Screen Recording permission. The image stays in memory and is not saved.")
                    .foregroundStyle(.secondary)
                Button(running ? "Capturing…" : "Run Capture Check") { run() }.disabled(running)
                if let error { Text(error).foregroundStyle(.orange) }
                if let result {
                    Image(nsImage: result.image).resizable().scaledToFit().frame(maxHeight: 220)
                        .border(.secondary)
                        .accessibilityLabel("Screenshot around the prompter")
                    Text("If you can read your script above, your audience can see it when you share \(result.displayName). If it is missing, this one capture method excluded it; other apps may differ.")
                        .bold()
                }
            }
            SwiftUI.Section("Your data") {
                Text("No account, analytics or adverts. The teleprompter makes no network requests of its own; the separate dashboard fetches website icons, and weather and Gmail if you set them up. Scripts and settings are stored on this Mac. Microphone audio is processed in memory and never recorded. Apple's speech service is contacted only if you allow server recognition in Voice Control.")
            }
        }
        .formStyle(.grouped)
    }

    private func run() {
        error = nil
        result = nil
        running = true
        model.prompter.show()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            do {
                let panel = model.overlay.panel
                guard let screen = panel.screen ?? NSScreen.main else { throw DocumentIO.Failure("No display found.") }
                result = try await CaptureTest.run(overlayFrame: panel.frame, screen: screen)
            } catch {
                self.error = error.localizedDescription
            }
            running = false
        }
    }
}

struct GeneralView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            SwiftUI.Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: { model.launchesAtLogin || model.loginNeedsApproval },
                                                        set: { model.setLaunchAtLogin($0) }))
                if model.loginNeedsApproval {
                    Text("Approve NotchFlow under System Settings → General → Login Items.").foregroundStyle(.orange)
                }
                Toggle("Hide the Dock icon (use the menu bar icon)", isOn: $model.settings.hideDockIcon)
            }
            SwiftUI.Section("Scripts") {
                Picker("Language for new scripts", selection: $model.settings.defaultLanguage) {
                    ForEach(Languages.all, id: \.self) { Text(Languages.name($0)).tag($0) }
                }
                Button("Show Data Folder in Finder") { NSWorkspace.shared.open(model.store.directory) }
                Button("Show Welcome Screen") { model.settings.onboarded = false }
            }
        }
        .formStyle(.grouped)
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            Text("NotchFlow").font(.largeTitle.bold())
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                .foregroundStyle(.secondary)
            Text("A free, local teleprompter for your Mac's notch.")
            Text("Built with Apple frameworks only. No third-party code or fonts are included.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
