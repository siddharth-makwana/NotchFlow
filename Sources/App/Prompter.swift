import AppKit
import AVFoundation
import Speech

/// Playback state: combines the scroll engine with voice detection and speech following.
final class Prompter: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published var isVisible = false
    @Published var expanded = false
    @Published var hovering = false
    @Published private(set) var countdown: Int?
    @Published private(set) var speaking = false
    @Published private(set) var message: String?
    @Published private(set) var level: Double = -80
    @Published private(set) var testingMicrophone = false
    @Published private(set) var shownProgress: Double = 0
    @Published private(set) var measuredWPM: Double?
    @Published private(set) var recognisedText = ""

    private unowned let model: AppModel
    private(set) var engine = ScrollEngine()
    private(set) var document = ScriptDocument.parse("")
    /// Bumped whenever the text changes so views re-lay it out.
    private(set) var documentVersion = 0
    /// Set by the overlay's text view after layout.
    var lineMap = LineMap(lines: [], wordCount: 0)
    var onVisualChange: () -> Void = {}

    private var aligner = SpeechAligner(words: [])
    private var detector = VoiceActivityDetector()
    private let speech = SpeechInput()
    private var followTarget: Double = 0
    private var countdownTimer: Timer?
    private var loadedID: UUID?
    private var lastPublished = Date.distantPast
    private var lastSaved = Date.distantPast
    private var paceSamples: [(time: Date, position: Int)] = []
    private var manualHoldUntil = Date.distantPast

    init(model: AppModel) { self.model = model }

    var progressFraction: Double {
        document.wordCount == 0 ? 0 : shownProgress / Double(document.wordCount)
    }

    var currentLineText: String {
        let start = Int(engine.progress)
        guard start < document.words.count else { return "End of script" }
        let end = min(document.words.count - 1, start + 9)
        let a = document.words[start].range, b = document.words[end].range
        return (document.text as NSString).substring(with: NSRange(location: a.location, length: NSMaxRange(b) - a.location))
    }

    // MARK: Loading

    func loadActiveScript() {
        guard let script = model.activeScript else { return }
        loadedID = script.id
        document = ScriptDocument.parse(script.text, durations: model.settings.pauseDurations)
        engine.load(wordCount: document.wordCount, pauses: document.pauses,
                    at: script.position >= Double(document.wordCount) ? 0 : script.position)
        documentChanged()
    }

    func reloadText() {
        guard let script = model.activeScript, script.id == loadedID else { return loadActiveScript() }
        let position = engine.progress
        document = ScriptDocument.parse(script.text, durations: model.settings.pauseDurations)
        engine.load(wordCount: document.wordCount, pauses: document.pauses, at: position)
        documentChanged()
        if isPlaying, countdown == nil, model.settings.mode != .automatic { startListening() }
    }

    private func documentChanged() {
        documentVersion += 1
        aligner = SpeechAligner(words: document.words.map(\.normalized), position: Int(engine.progress))
        followTarget = engine.progress
        publishProgress(force: true)
        onVisualChange()
    }

    // MARK: Transport

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard !isPlaying else { return }
        if loadedID != model.library.activeID { loadActiveScript() }
        guard document.wordCount > 0 else {
            message = "This script is empty."
            show()
            return
        }
        stopMicrophoneTest()
        show()
        message = nil
        if engine.isFinished { seek(to: 0) }
        isPlaying = true
        paceSamples = []
        let seconds = model.settings.countdown
        if seconds > 0 {
            countdown = seconds
            countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
                guard let self, let left = self.countdown else { return timer.invalidate() }
                if left > 1 {
                    self.countdown = left - 1
                } else {
                    timer.invalidate()
                    self.countdown = nil
                    self.begin()
                }
            }
        } else {
            begin()
        }
        onVisualChange()
    }

    private func begin() {
        if model.settings.mode != .automatic { startListening() }
        onVisualChange()
    }

    func pause() {
        countdownTimer?.invalidate()
        countdown = nil
        guard isPlaying else { return }
        isPlaying = false
        stopListening()
        savePosition()
        publishProgress(force: true)
        onVisualChange()
    }

    func restart() {
        seek(to: 0)
        savePosition()
    }

    func skip(words: Int) { seek(to: engine.progress + Double(words)) }

    func seek(to position: Double) {
        engine.seek(to: position)
        aligner.reset(to: Int(engine.progress))
        followTarget = engine.progress
        paceSamples = []
        publishProgress(force: true)
        onVisualChange()
    }

    /// Manual scrolling by `points` of text height.
    func scrub(points: Double) {
        guard !lineMap.lines.isEmpty else { return }
        let offset = lineMap.offset(forProgress: engine.progress)
        manualHoldUntil = Date().addingTimeInterval(0.6)
        seek(to: lineMap.progress(forOffset: offset + points))
        if !isPlaying { savePosition() }
    }

    /// Called once per frame by the overlay while playing.
    func tick(_ dt: Double) {
        guard isPlaying, countdown == nil, Date() >= manualHoldUntil else { return }
        switch model.settings.mode {
        case .automatic: engine.advance(by: dt, wpm: model.settings.wpm)
        case .voice: if speaking { engine.advance(by: dt, wpm: model.settings.wpm) }
        case .follow: engine.approach(followTarget, dt: dt)
        }
        publishProgress(force: false)
        if Date().timeIntervalSince(lastSaved) > 5 { savePosition() }
        if engine.isFinished { finish() }
    }

    private func finish() {
        pause()
        if model.settings.collapseWhenStopped { hide() }
    }

    private func publishProgress(force: Bool) {
        if force || Date().timeIntervalSince(lastPublished) > 0.25 {
            lastPublished = Date()
            shownProgress = engine.progress
        }
    }

    private func savePosition() {
        lastSaved = Date()
        guard let id = loadedID else { return }
        let position = engine.progress
        model.update(id) { $0.position = position }
    }

    // MARK: Visibility

    /// The language chosen for speech, also used by AI NotchFlow.
    var speechLanguage: String { model.settings.defaultLanguage }

    func show() { model.overlay.show() }

    func hide() {
        pause()
        model.overlay.hide()
    }

    func toggleVisibility() { isVisible ? hide() : show() }

    func settingsDidChange(restartAudio: Bool) {
        detector.sensitivity = model.settings.sensitivity
        detector.silenceDuration = model.settings.silenceDuration
        if restartAudio {
            if testingMicrophone {
                stopMicrophoneTest()
                startMicrophoneTest()
            } else if isPlaying, countdown == nil {
                stopListening()
                followTarget = engine.progress
                aligner.reset(to: Int(engine.progress))
                if model.settings.mode != .automatic { startListening() }
            }
        }
        onVisualChange()
    }

    // MARK: Listening

    private func startListening() {
        detector = VoiceActivityDetector(sensitivity: model.settings.sensitivity,
                                         silenceDuration: model.settings.silenceDuration)
        let follow = model.settings.mode == .follow
        let language = model.activeScript?.language ?? model.settings.defaultLanguage
        SpeechInput.requestAccess(speechToo: follow) { [weak self] problem in
            guard let self, self.isPlaying else { return }
            if let problem { self.fail(problem); return }
            var options = SpeechInput.Options(deviceID: self.model.settings.microphoneID)
            if follow {
                options.locale = Locale(identifier: language)
                options.allowServer = self.model.settings.allowServerRecognition
                options.hints = Array(Set(self.document.words.map(\.normalized).filter { $0.count > 5 }).prefix(100))
            }
            self.speech.onLevel = { [weak self] in self?.heard(level: $0, duration: $1) }
            self.speech.onTranscript = { [weak self] in self?.heard(transcript: $0) }
            self.speech.onError = { [weak self] in self?.fail($0) }
            self.speech.start(options)
        }
    }

    private func stopListening() {
        speech.stop()
        speaking = false
        level = -80
        recognisedText = ""
    }

    private func fail(_ problem: String) {
        pause()
        stopMicrophoneTest()
        message = problem
        model.notice = problem
    }

    private func heard(level value: Double, duration: Double) {
        detector.sensitivity = model.settings.sensitivity
        detector.silenceDuration = model.settings.silenceDuration
        let now = detector.process(level: value, dt: duration)
        if now != speaking { speaking = now; onVisualChange() }
        if testingMicrophone { level = value }
    }

    private func heard(transcript: String) {
        guard isPlaying, model.settings.mode == .follow, Date() >= manualHoldUntil else { return }
        recognisedText = String(transcript.suffix(80))
        guard let position = aligner.update(heard: SpeechAligner.words(in: transcript)) else { return }
        followTarget = Double(position)
        measurePace(position)
        onVisualChange()
    }

    private func measurePace(_ position: Int) {
        let now = Date()
        if let last = paceSamples.last, now.timeIntervalSince(last.time) > 3 || position < last.position {
            paceSamples = []           // a silence or a jump would distort the figure
        }
        paceSamples.append((now, position))
        paceSamples.removeAll { now.timeIntervalSince($0.time) > 20 }
        guard let first = paceSamples.first, now.timeIntervalSince(first.time) >= 5 else { return }
        let pace = Double(position - first.position) / now.timeIntervalSince(first.time) * 60
        guard pace > 40, pace < 320 else { return }
        measuredWPM = pace
        if model.settings.adaptSpeed {
            let blended = (model.settings.wpm * 0.9 + pace * 0.1).rounded()
            model.settings.wpm = min(300, max(60, blended))
        }
    }

    // MARK: Microphone test

    func startMicrophoneTest() {
        pause()
        testingMicrophone = true
        detector = VoiceActivityDetector(sensitivity: model.settings.sensitivity,
                                         silenceDuration: model.settings.silenceDuration)
        SpeechInput.requestAccess(speechToo: false) { [weak self] problem in
            guard let self, self.testingMicrophone else { return }
            if let problem { self.fail(problem); return }
            self.speech.onLevel = { [weak self] in self?.heard(level: $0, duration: $1) }
            self.speech.onTranscript = { _ in }
            self.speech.onError = { [weak self] in self?.fail($0) }
            self.speech.start(.init(deviceID: self.model.settings.microphoneID))
        }
    }

    func stopMicrophoneTest() {
        guard testingMicrophone else { return }
        testingMicrophone = false
        stopListening()
    }
}
