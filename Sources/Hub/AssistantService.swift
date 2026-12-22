import AppKit
import ScreenCaptureKit
import Speech

/// AI NotchFlow: listens to what the Mac is playing, writes it down with on-device speech
/// recognition and asks a model running in Ollama on this Mac. Nothing is recorded or saved,
/// and nothing leaves the computer. Off until switched on, every time.
final class AssistantService: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    @Published private(set) var listening = false
    @Published private(set) var starting = false
    @Published private(set) var heard = ""
    @Published private(set) var answer = ""
    @Published private(set) var thinking = false
    @Published private(set) var problem: String?
    @Published private(set) var model: String?
    /// True when macOS still needs to be told to allow audio capture.
    @Published private(set) var needsPermission = false

    static let server = URL(string: "http://127.0.0.1:11434")!

    private let queue = DispatchQueue(label: "app.notchflow.assistant")
    // Touched only on `queue`.
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var pause: DispatchWorkItem?
    private var latest = ""
    private var generation = 0
    private var failures = 0
    // Touched only on the main thread.
    private var stream: SCStream?
    private var reply: Task<Void, Never>?
    private var history: [(String, String)] = []
    private var session = 0

    // MARK: Switching on and off

    @MainActor func start(language: String) {
        guard !listening, !starting else { return }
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
                queue.async { self.failures = 0; self.beginRequest() }
                try await stream.startCapture()
                guard current == session else { try? await stream.stopCapture(); return }
                self.stream = stream
                listening = true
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
        let stream = stream
        self.stream = nil
        Task { try? await stream?.stopCapture() }
        queue.async { [self] in
            generation += 1
            pause?.cancel()
            task?.cancel()
            task = nil
            request = nil
            latest = ""
        }
    }

    @MainActor func clear() {
        heard = ""
        answer = ""
        history = []
    }

    @MainActor private func fail(_ text: String) {
        stop()
        problem = text
    }

    /// Speech recognition and the local model must both be ready.
    @MainActor private func prepare(language: String) async throws {
        let status = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) } }
        guard status == .authorized else {
            throw DocumentIO.Failure("Speech recognition is off. Turn it on under Privacy & Security → Speech Recognition.")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.supportsOnDeviceRecognition else {
            throw DocumentIO.Failure("On-device speech is not installed for \(language). Add it under Keyboard → Dictation.")
        }
        queue.sync { self.recognizer = recognizer }
        model = try await Self.readyModel()
    }

    /// Starts Ollama if it is installed but not running, and returns the model to use.
    static func readyModel() async throws -> String {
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
        guard let model = AssistantText.pickModel(names) else {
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

    /// Lets the self-test ask a question without starting audio capture.
    @MainActor func useModelForTesting(_ name: String?) { model = name }

    // MARK: Audio to text

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio { request?.appendAudioSampleBuffer(sampleBuffer) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { if self.listening { self.fail("Listening stopped: \(error.localizedDescription)") } }
    }

    private func beginRequest() {
        guard let recognizer else { return }
        generation += 1
        let current = generation
        task?.cancel()
        latest = ""
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        self.request = request
        let started = Date()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            self.queue.async {
                guard current == self.generation else { return }
                if let result {
                    self.failures = 0
                    self.latest = result.bestTranscription.formattedString
                    let text = self.latest
                    DispatchQueue.main.async { if self.listening { self.heard = text } }
                    self.waitForPause()
                }
                if result?.isFinal == true {
                    self.finishUtterance()
                } else if error != nil {
                    // Silence also ends a request; only repeated instant failures are a fault.
                    self.failures = Date().timeIntervalSince(started) < 1 ? self.failures + 1 : 0
                    if self.failures > 5 {
                        DispatchQueue.main.async { self.fail("Speech recognition keeps failing. Check Keyboard → Dictation.") }
                    } else if self.latest.isEmpty {
                        self.queue.asyncAfter(deadline: .now() + 0.5) { if current == self.generation { self.beginRequest() } }
                    } else {
                        self.finishUtterance()
                    }
                }
            }
        }
    }

    /// A moment of silence means the sentence is over.
    private func waitForPause() {
        pause?.cancel()
        let current = generation
        let work = DispatchWorkItem { [weak self] in
            if let self, current == self.generation { self.finishUtterance() }
        }
        pause = work
        queue.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func finishUtterance() {
        pause?.cancel()
        let text = latest
        beginRequest()
        guard AssistantText.worthAnswering(text) else { return }
        DispatchQueue.main.async { if self.listening { self.ask(text) } }
    }

    // MARK: The local model

    @MainActor func ask(_ question: String) {
        guard let model else { return }
        reply?.cancel()
        heard = question
        thinking = true
        let past = history.suffix(3)
        reply = Task { @MainActor in
            var draft = ""
            do {
                var messages = [["role": "system", "content": """
                You help the user during a live conversation. You are given what another person just said. \
                Reply with what the user could say back: at most four short sentences, plain text, no preamble. \
                Never invent facts about the user. If nothing needs a reply, answer exactly SKIP.
                """]]
                for (asked, said) in past {
                    messages.append(["role": "user", "content": asked])
                    messages.append(["role": "assistant", "content": said])
                }
                messages.append(["role": "user", "content": question])
                var request = URLRequest(url: Self.server.appendingPathComponent("api/chat"))
                request.httpMethod = "POST"
                request.timeoutInterval = 60
                request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "messages": messages, "stream": true])
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DocumentIO.Failure("The model did not answer.") }
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    guard let token = AssistantText.token(fromLine: line) else { continue }
                    draft += token.text
                    if let text = AssistantText.display(draft) { answer = text }
                    if token.done { break }
                }
                if let text = AssistantText.display(draft) { history.append((question, text)) }
                problem = nil
            } catch {
                if Task.isCancelled { return }
                problem = error.localizedDescription
            }
            thinking = false
        }
    }
}
