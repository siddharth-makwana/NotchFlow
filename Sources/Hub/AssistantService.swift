import AppKit
import ScreenCaptureKit
import Speech

/// AI NotchFlow: listens to what the Mac is playing and to your microphone, writes it down with on-device speech
/// recognition and asks a model for an answer. By default that is a model running in Ollama on this Mac, and
/// nothing leaves the computer; with a cloud model chosen in settings, the words heard are sent to it, never the
/// sound. Nothing is recorded or saved. Off until switched on, every time.
final class AssistantService: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    @Published private(set) var listening = false
    @Published private(set) var starting = false
    @Published private(set) var heard = ""
    @Published private(set) var answer = ""
    @Published private(set) var thinking = false
    @Published private(set) var problem: String?
    @Published private(set) var model: String?
    /// The chat models installed in Ollama, for the menu. Empty while Ollama is not running.
    @Published private(set) var localModels: [String] = []
    /// Where answers come from in this session.
    private var backend = AssistantBackend()
    /// Read from the Keychain once per launch: every read can put a password prompt on screen.
    private var keys: [AssistantProvider: String] = [:]
    /// True when macOS still needs to be told to allow audio capture.
    @Published private(set) var needsPermission = false
    /// Whether the last words heard were yours.
    @Published private(set) var heardMe = false
    @Published private(set) var hearingMe = false
    private var theyLastSpoke = Date.distantPast
    /// Your microphone is included unless you switch it off.
    @Published var hearsMe = UserDefaults.standard.object(forKey: "assistantHearsMe") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(hearsMe, forKey: "assistantHearsMe")
            Task { @MainActor in if self.listening { self.hearsMe ? self.startMicrophone() : self.mic.stop() } }
        }
    }

    static let server = URL(string: "http://127.0.0.1:11434")!

    private let queue = DispatchQueue(label: "app.notchflow.assistant")
    // Touched only on `queue`.
    private var theirCutter = Utterances()
    // Touched only on the microphone's queue.
    private var myCutter = Utterances()
    // Touched only on the main thread.
    private var stream: SCStream?
    private var reply: Task<Void, Never>?
    private var history: [(String, String)] = []
    private let mic = SpeechInput()
    private let transcriber = Transcriber()
    private var language = "en-US"
    private var theirs = ""
    /// Things you said that needed no answer, sent along with the next question.
    private var context: [String] = []
    private var session = 0

    // MARK: Switching on and off

    @MainActor func start(language: String, backend: AssistantBackend = AssistantBackend()) {
        // The self-test runs from a shell, where macOS would kill it for asking.
        guard !listening, !starting, !CommandLine.arguments.contains("--selftest") else { return }
        self.language = language
        self.backend = backend
        problem = nil
        needsPermission = false
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            needsPermission = true
            problem = "Allow NotchFlow under Screen & System Audio Recording, then quit and reopen it."
            return
        }
        starting = true
        session += 1
        let current = session
        Task { @MainActor in
            do {
                try await prepare(language: language)
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard current == session else { return }
                guard let display = content.displays.first else { throw DocumentIO.Failure("No display to listen to.") }
                let configuration = SCStreamConfiguration()
                configuration.capturesAudio = true
                configuration.excludesCurrentProcessAudio = true
                configuration.sampleRate = 16_000
                configuration.channelCount = 1
                // Only the sound is wanted; keep the picture as small as allowed.
                configuration.width = 2
                configuration.height = 2
                configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []),
                                      configuration: configuration, delegate: self)
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                queue.async { self.theirCutter = Utterances() }
                transcriber.onText = { [weak self] speaker, text in MainActor.assumeIsolated { self?.transcribed(text, from: speaker) } }
                transcriber.onFailure = { [weak self] message in MainActor.assumeIsolated { self?.fail(message) } }
                try await stream.startCapture()
                guard current == session else { try? await stream.stopCapture(); return }
                self.stream = stream
                listening = true
                if hearsMe { startMicrophone() }
            } catch {
                if current == session { fail(error.localizedDescription) }
            }
            starting = false
        }
    }

    @MainActor func stop() {
        session += 1
        listening = false
        starting = false
        thinking = false
        reply?.cancel()
        reply = nil
        mic.stop()
        transcriber.stop()
        theirs = ""
        theyLastSpoke = .distantPast
        hearingMe = false
        let stream = stream
        self.stream = nil
        Task { try? await stream?.stopCapture() }
    }

    @MainActor func clear() {
        heard = ""
        answer = ""
        history = []
        context = []
    }

    @MainActor private func fail(_ text: String) {
        stop()
        problem = text
    }

    /// Speech recognition and the model must both be ready.
    @MainActor private func prepare(language: String) async throws {
        let status = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) } }
        guard status == .authorized else {
            throw DocumentIO.Failure("Speech recognition is off. Turn it on under Privacy & Security → Speech Recognition.")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.supportsOnDeviceRecognition else {
            throw DocumentIO.Failure("On-device speech is not installed for \(language). Add it under Keyboard → Dictation.")
        }
        transcriber.start(recognizer)
        model = backend.provider == .local ? try await Self.readyModel(preferred: backend.model) : try cloudModel()
        refreshModels()
    }

    /// A new choice of model takes over without ending a session that is running.
    @MainActor func change(to backend: AssistantBackend) {
        guard backend != self.backend, listening || starting else { return }
        guard listening else { return stop() }
        reply?.cancel()
        thinking = false
        self.backend = backend
        let current = session
        Task { @MainActor in
            do {
                let name = backend.provider == .local ? try await Self.readyModel(preferred: backend.model) : try cloudModel()
                if current == session, backend == self.backend { model = name; problem = nil }
            } catch {
                if current == session, backend == self.backend { fail(error.localizedDescription) }
            }
        }
    }

    /// Asks Ollama, if it is running, which models it has.
    @MainActor func refreshModels() {
        Task { @MainActor in
            if let names = await Self.installedModels() { localModels = names.filter { !$0.lowercased().contains("embed") } }
        }
    }

    /// A cloud model needs a model name, a usable address and a key before anything is listened to.
    @MainActor private func cloudModel() throws -> String {
        guard !backend.model.isEmpty else { throw DocumentIO.Failure("Enter a model name for \(backend.provider.title) in Dashboard Settings.") }
        guard CloudChat.endpoint(backend) != nil else {
            throw DocumentIO.Failure("The address in Dashboard Settings must start with https://.")
        }
        if keys[backend.provider] == nil {
            guard let key = Keychain.password(account: backend.provider.rawValue, service: Keychain.assistant) else {
                throw DocumentIO.Failure("Add an API key for \(backend.provider.title) in Dashboard Settings.")
            }
            keys[backend.provider] = key
            // Saving it again makes this build the item's owner, so the next launch is not asked.
            _ = Keychain.save(key, account: backend.provider.rawValue, service: Keychain.assistant)
        }
        return backend.model
    }

    /// Called when a key is saved or forgotten in settings.
    @MainActor func keyChanged(for provider: AssistantProvider, to key: String?) {
        keys[provider] = key
        if backend.provider == provider { stop() }
    }

    /// Starts Ollama if it is installed but not running, and returns the model to use.
    static func readyModel(preferred: String = "") async throws -> String {
        var names = await installedModels()
        if names == nil, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
            for _ in 0..<30 where names == nil {
                try await Task.sleep(nanoseconds: 500_000_000)
                names = await installedModels()
            }
        }
        guard let names else { throw DocumentIO.Failure("Ollama is not running. Open the Ollama app and try again.") }
        guard let model = AssistantText.pickModel(names, preferred: preferred) else {
            throw DocumentIO.Failure("Ollama has no model yet. In Terminal run: ollama pull llama3.2")
        }
        return model
    }

    private static func installedModels() async -> [String]? {
        var request = URLRequest(url: server.appendingPathComponent("api/tags"))
        request.timeoutInterval = 2
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return nil }
        return models.compactMap { $0["name"] as? String }
    }

    /// Lets the self-test ask a question without starting audio capture or touching the Keychain.
    @MainActor func useForTesting(_ backend: AssistantBackend, key: String? = nil) {
        self.backend = backend
        keys[backend.provider] = key
        model = backend.model.isEmpty ? nil : backend.model
        answer = ""
        problem = nil
    }

    // MARK: Your microphone

    @MainActor private func startMicrophone() {
        let current = session
        SpeechInput.requestAccess(speechToo: true) { [weak self] refused in
            guard let self, current == self.session, self.listening, self.hearsMe else { return }
            if let refused { self.problem = refused; return }
            self.mic.onError = { [weak self] message in self?.problem = message }
            self.mic.onSamples = { [weak self] samples in
                guard let self else { return }
                let sentence = self.myCutter.add(samples)
                let speaking = self.myCutter.isSpeaking
                DispatchQueue.main.async {
                    guard self.listening else { return }
                    if self.hearingMe != speaking { self.hearingMe = speaking }
                    if let sentence { self.transcriber.add(sentence, from: .me) }
                }
            }
            self.mic.start(SpeechInput.Options(deviceID: ""))
        }
    }

    // MARK: Audio to text

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        var samples: [Float] = []
        try? sampleBuffer.withAudioBufferList { list, _ in
            if let data = list.first?.mData?.assumingMemoryBound(to: Float.self) {
                samples = Array(UnsafeBufferPointer(start: data, count: sampleBuffer.numSamples))
            }
        }
        guard let sentence = theirCutter.add(samples) else { return }
        DispatchQueue.main.async { if self.listening { self.transcriber.add(sentence, from: .them) } }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { if self.listening { self.fail("Listening stopped: \(error.localizedDescription)") } }
    }

    @MainActor private func transcribed(_ text: String, from speaker: Transcriber.Speaker) {
        guard listening else { return }
        if speaker == .them {
            theirs = text
            theyLastSpoke = Date()
        } else if AssistantText.isEcho(text, of: theirs) || AssistantText.isEcho(text, of: answer) {
            return   // the speakers, or you reading the suggestion out
        }
        heard = text
        heardMe = speaker == .me
        if speaker == .them {
            if AssistantText.worthAnswering(text) { ask(text) }
        } else if AssistantText.answersMe(text, othersTalking: Date().timeIntervalSince(theyLastSpoke) < 60) {
            ask(text, fromMe: true)
        } else {
            context = Array((context + [text]).suffix(4))
        }
    }

    // MARK: The model

    @MainActor func ask(_ question: String, fromMe: Bool = false) {
        guard let model else { return }
        reply?.cancel()
        heard = question
        heardMe = fromMe
        thinking = true
        let said = context.map { "I said: \($0)\n" }.joined()
        context = []
        let line = said + (fromMe ? "I am asking you: " : "They said: ") + question
        let past = history.suffix(3)
        let backend = backend
        let before = answer
        reply = Task { @MainActor in
            var draft = ""
            do {
                let system = """
                You write the words the user says next in a live conversation. Lines start with who spoke. \
                When they ask the user something, give the user's answer to it, in the first person, ready to read \
                aloud. When the user is asking you, answer them directly. At most three short sentences of plain \
                text. No preamble such as "You could say", and do not answer a question with a question. \
                Never invent names, employers or numbers about the user. \(fromMe ? "The user is asking you now: always answer." : "If nothing needs a reply, answer exactly SKIP.")
                """
                var turns: [[String: String]] = []
                for (asked, said) in past {
                    turns.append(["role": "user", "content": asked])
                    turns.append(["role": "assistant", "content": said])
                }
                turns.append(["role": "user", "content": line])
                let cloud = backend.provider != .local
                var request: URLRequest
                if cloud {
                    guard let made = CloudChat.request(backend, key: keys[backend.provider] ?? "", system: system, turns: turns) else {
                        throw DocumentIO.Failure("The address in Dashboard Settings must start with https://.")
                    }
                    request = made
                } else {
                    request = URLRequest(url: Self.server.appendingPathComponent("api/chat"))
                    request.httpMethod = "POST"
                    request.timeoutInterval = 60
                    request.httpBody = try JSONSerialization.data(withJSONObject: [
                        "model": model, "messages": [["role": "system", "content": system]] + turns, "stream": true])
                }
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else {
                    guard cloud else { throw DocumentIO.Failure("The model did not answer.") }
                    // The provider says what was wrong in a short body.
                    var body = Data()
                    for try await byte in bytes where body.count < 8192 { body.append(byte) }
                    throw DocumentIO.Failure(CloudChat.problem(status: status, body: body))
                }
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    var done = false
                    if cloud {
                        switch CloudChat.event(fromLine: line, from: backend.provider) {
                        case .text(let text): draft += text
                        case .done: done = true
                        case .declined:
                            // Words already shown are not an answer the model stands by.
                            answer = before
                            throw DocumentIO.Failure("The model declined to answer that.")
                        case .failed(let message): throw DocumentIO.Failure(message)
                        case nil: continue
                        }
                    } else if let token = AssistantText.token(fromLine: line) {
                        draft += token.text
                        done = token.done
                    } else {
                        continue
                    }
                    if let text = AssistantText.display(draft) { answer = text }
                    if done { break }
                }
                if let text = AssistantText.display(draft) { history.append((line, text)) }
                problem = nil
            } catch {
                if Task.isCancelled { return }
                problem = error.localizedDescription
            }
            thinking = false
        }
    }
}
