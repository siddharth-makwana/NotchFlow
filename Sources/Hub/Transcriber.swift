import AVFoundation
import Speech

/// Turns finished sentences into text, strictly one at a time: macOS cancels a running
/// recognition as soon as a second one starts. Used on the main thread only.
final class Transcriber {
    enum Speaker { case them, me }

    var onText: (Speaker, String) -> Void = { _, _ in }
    var onFailure: (String) -> Void = { _ in }
    private var recognizer: SFSpeechRecognizer?
    private var waiting: [(speaker: Speaker, samples: [Float])] = []
    private var task: SFSpeechRecognitionTask?
    private var busy = false
    private var generation = 0
    private var failures = 0

    func start(_ recognizer: SFSpeechRecognizer) {
        stop()
        self.recognizer = recognizer
    }

    func stop() {
        generation += 1
        waiting = []
        task?.cancel()
        task = nil
        recognizer = nil
        busy = false
        failures = 0
    }

    func add(_ samples: [Float], from speaker: Speaker) {
        // Their sentences go first, so an echo of them in your microphone can be recognised as one.
        let place = speaker == .them ? waiting.firstIndex { $0.speaker == .me } ?? waiting.endIndex : waiting.endIndex
        waiting.insert((speaker, samples), at: place)
        // Falling far behind helps nobody.
        if waiting.count > 4 { waiting.removeFirst() }
        next()
    }

    private func next() {
        guard !busy, let recognizer, !waiting.isEmpty else { return }
        let (speaker, samples) = waiting.removeFirst()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(Utterances.sampleRate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        busy = true
        generation += 1
        let current = generation
        var earlier = "", latest = ""
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, current == self.generation else { return }
                if let text = result?.bestTranscription.formattedString, !text.isEmpty {
                    // After a long pause the recogniser starts its text over; keep what came before.
                    if !latest.isEmpty, text.count < latest.count / 2 { earlier += latest + " " }
                    latest = text
                }
                guard error != nil || result?.isFinal == true else { return }
                self.busy = false
                self.task = nil
                let heard = (earlier + latest).trimmingCharacters(in: .whitespaces)
                if !heard.isEmpty {
                    self.failures = 0
                    self.onText(speaker, heard)
                } else if let error = error as NSError?, error.code != 1110 {   // 1110: only noise
                    self.failures += 1
                    if self.failures >= 3 { return self.onFailure("Speech recognition failed: \(error.localizedDescription)") }
                }
                self.next()
            }
        }
        request.append(buffer)
        request.endAudio()
    }
}
