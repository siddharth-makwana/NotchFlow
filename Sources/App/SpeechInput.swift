import AVFoundation
import Speech

/// Microphone capture and speech recognition. Audio is analysed in memory and never written to disk.
final class SpeechInput: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    struct Options {
        var deviceID: String
        var locale: Locale?            // nil = level metering only
        var allowServer = false
        var hints: [String] = []
        init(deviceID: String) { self.deviceID = deviceID }
    }

    /// All callbacks arrive on the main queue.
    var onLevel: (Double, Double) -> Void = { _, _ in }
    var onTranscript: (String) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    /// The raw 16 kHz samples, called on the audio queue.
    var onSamples: (([Float]) -> Void)?

    private let queue = DispatchQueue(label: "app.notchflow.audio")
    // Everything below is touched only on `queue`.
    private var session: AVCaptureSession?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var options: Options?
    private var generation = 0
    private var failures = 0
    private var requestStarted = Date()
    private var filterState: (x: Float, y: Float) = (0, 0)

    static var microphones: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
    }

    static func supportsOnDevice(_ identifier: String) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: identifier))?.supportsOnDeviceRecognition ?? false
    }

    static func requestAccess(speechToo: Bool, completion: @escaping (String?) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                guard granted else {
                    return completion("Microphone access is off. Turn it on in System Settings → Privacy & Security → Microphone.")
                }
                guard speechToo else { return completion(nil) }
                SFSpeechRecognizer.requestAuthorization { status in
                    DispatchQueue.main.async {
                        completion(status == .authorized ? nil :
                            "Speech recognition is off. Turn it on in System Settings → Privacy & Security → Speech Recognition.")
                    }
                }
            }
        }
    }

    func start(_ options: Options) {
        queue.async { [self] in
            teardown()
            self.options = options
            failures = 0

            let device = Self.microphones.first { $0.uniqueID == options.deviceID } ?? AVCaptureDevice.default(for: .audio)
            guard let device, let input = try? AVCaptureDeviceInput(device: device) else {
                return report("No microphone is available.")
            }
            let capture = AVCaptureSession()
            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ]
            guard capture.canAddInput(input), capture.canAddOutput(output) else {
                return report("The selected microphone cannot be used.")
            }
            capture.addInput(input)
            capture.addOutput(output)
            output.setSampleBufferDelegate(self, queue: queue)

            if let locale = options.locale {
                guard let recognizer = SFSpeechRecognizer(locale: locale) else {
                    return report("Speech recognition does not support \(locale.identifier).")
                }
                guard recognizer.isAvailable else {
                    return report("Speech recognition is not available right now. Check that Dictation is enabled in System Settings → Keyboard.")
                }
                if !recognizer.supportsOnDeviceRecognition && !options.allowServer {
                    return report("On-device recognition is not installed for \(locale.identifier). Add the language under System Settings → Keyboard → Dictation, or allow Apple server recognition in Voice Control.")
                }
                self.recognizer = recognizer
                beginRequest()
            }
            session = capture
            capture.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in teardown() }
    }

    private func teardown() {
        generation += 1
        session?.stopRunning()
        session = nil
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil
        options = nil
    }

    private func report(_ text: String) {
        teardown()
        DispatchQueue.main.async { self.onError(text) }
    }

    private func beginRequest() {
        guard let recognizer, let options else { return }
        generation += 1
        let current = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = options.hints
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        requestStarted = Date()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let failure = error as NSError?
            self.queue.async {
                guard current == self.generation else { return }
                if let text, !text.isEmpty {
                    self.failures = 0
                    DispatchQueue.main.async { self.onTranscript(text) }
                }
                if let failure {
                    // 1110 means "no speech heard", which is normal during a silence.
                    if failure.code != 1110 { self.failures += 1 }
                    if self.failures >= 3 {
                        return self.report("Speech recognition stopped: \(failure.localizedDescription)")
                    }
                }
                if final || failure != nil {
                    self.task = nil
                    self.request = nil
                    self.queue.asyncAfter(deadline: .now() + 0.3) {
                        if current == self.generation { self.beginRequest() }
                    }
                }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard session != nil, let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
        let count = samples.count
        guard count > 0, samples.withUnsafeMutableBytes({
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
        }) == kCMBlockBufferNoErr else { return }

        // A 100 Hz high-pass keeps rumble and handling noise out of the level measurement.
        var sum: Float = 0
        var (x1, y1) = filterState
        for x in samples {
            let y = 0.962 * (y1 + x - x1)
            x1 = x; y1 = y
            sum += y * y
        }
        filterState = (x1, y1)
        let decibels = 20 * log10(Double(max(sqrt(sum / Float(count)), 0.000_01)))
        let duration = Double(count) / 16_000
        DispatchQueue.main.async { self.onLevel(decibels, duration) }

        onSamples?(samples)
        request?.appendAudioSampleBuffer(sampleBuffer)
        // Recognition requests degrade when very long; roll over during a long session.
        if request != nil, Date().timeIntervalSince(requestStarted) > 55 {
            requestStarted = Date()
            request?.endAudio()
            request = nil
        }
    }
}
