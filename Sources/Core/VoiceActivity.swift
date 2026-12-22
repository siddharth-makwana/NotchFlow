import Foundation

/// Energy-based voice activity detector with an adaptive noise floor and hysteresis.
public struct VoiceActivityDetector {
    /// 0 (needs a loud voice) ... 1 (picks up quiet speech).
    public var sensitivity: Double
    /// Silence that must elapse before speech is considered over.
    public var silenceDuration: Double
    public private(set) var isSpeaking = false
    public private(set) var noiseFloor: Double = -55
    private var loudTime = 0.0
    private var quietTime = 0.0

    public init(sensitivity: Double = 0.5, silenceDuration: Double = 0.8) {
        self.sensitivity = sensitivity
        self.silenceDuration = silenceDuration
    }

    public var threshold: Double {
        let margin = 18 - 14 * min(1, max(0, sensitivity))     // 4 ... 18 dB above the floor
        let absolute = -30 - 30 * min(1, max(0, sensitivity))  // -60 ... -30 dBFS
        return max(noiseFloor + margin, absolute)
    }

    /// `level` is the buffer RMS in dBFS; `dt` its length in seconds.
    @discardableResult
    public mutating func process(level: Double, dt: Double) -> Bool {
        let level = max(-100, min(0, level))
        let loud = level > threshold

        // The floor follows quiet passages quickly and rises slowly, so steady noise
        // (fans, traffic) is absorbed without speech dragging the floor upward.
        if level < noiseFloor {
            noiseFloor += (level - noiseFloor) * min(1, dt * 4)
        } else if !loud {
            noiseFloor += (level - noiseFloor) * min(1, dt * 0.8)
        } else {
            noiseFloor += min(level - noiseFloor, dt * 0.6)
        }

        if loud {
            loudTime += dt
            quietTime = 0
            if loudTime >= 0.08 { isSpeaking = true }
        } else {
            quietTime += dt
            loudTime = 0
            if quietTime >= silenceDuration { isSpeaking = false }
        }
        return isSpeaking
    }

    public mutating func reset() {
        isSpeaking = false; loudTime = 0; quietTime = 0; noiseFloor = -55
    }
}
