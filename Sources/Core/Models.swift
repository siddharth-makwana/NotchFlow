import Foundation

public struct Script: Codable, Identifiable, Equatable {
    public var id: UUID
    public var title: String
    public var text: String
    public var created: Date
    public var modified: Date
    public var lastOpened: Date
    /// Reading position in words.
    public var position: Double
    /// Speech recognition locale, e.g. "en-US" or "hi-IN".
    public var language: String

    public init(id: UUID = UUID(), title: String, text: String = "", language: String = "en-US", now: Date = Date()) {
        self.id = id; self.title = title; self.text = text; self.language = language
        created = now; modified = now; lastOpened = now; position = 0
    }
}

public struct Library: Codable, Equatable {
    public var scripts: [Script]
    public var activeID: UUID?
    public init(scripts: [Script] = [], activeID: UUID? = nil) {
        self.scripts = scripts; self.activeID = activeID
    }

    public func search(_ query: String) -> [Script] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return scripts }
        return scripts.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.text.localizedCaseInsensitiveContains(q)
        }
    }

    public var recent: [Script] { Array(scripts.sorted { $0.lastOpened > $1.lastOpened }.prefix(5)) }

    public func uniqueTitle(_ base: String) -> String {
        let taken = Set(scripts.map(\.title))
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}

public enum ScrollMode: String, Codable, CaseIterable, Identifiable {
    case automatic, voice, follow
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .voice: return "Voice activated"
        case .follow: return "Speech following"
        }
    }
}

public enum TextAlign: String, Codable, CaseIterable, Identifiable {
    case left, center, right
    public var id: String { rawValue }
}

public enum FontStyle: String, Codable, CaseIterable, Identifiable {
    case system, serif, rounded, mono, dyslexic, custom
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .system: return "Default"
        case .serif: return "Serif"
        case .rounded: return "Round"
        case .mono: return "Mono"
        case .dyslexic: return "Dyslexic"
        case .custom: return "Other"
        }
    }
}

public enum FontWeightChoice: String, Codable, CaseIterable, Identifiable {
    case light, regular, medium, semibold, bold
    public var id: String { rawValue }
}

public enum AppAppearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    public var id: String { rawValue }
}

/// Everything that decides how the overlay looks.
public struct Look: Codable, Equatable {
    public var fontStyle: FontStyle = .system
    public var customFont: String = "Helvetica Neue"
    public var fontWeight: FontWeightChoice = .medium
    public var fontSize: Double = 20
    public var textColor: String = "#F2F2F2"
    public var backgroundColor: String = "#000000"
    public var backgroundOpacity: Double = 1
    public var highlightColor: String = "#FFD60A"
    public var lineSpacing: Double = 5
    public var alignment: TextAlign = .left
    /// Translucent lower edge and a fine rim of light. Off gives flat colour.
    public var glass: Bool = true
    public var cornerRadius: Double = 32
    public var margin: Double = 24
    public var visibleLines: Int = 3
    public var fadeLines: Bool = true
    public var highlightLine: Bool = false
    public var highlightWord: Bool = true
    public var readingGuide: Bool = false
    /// How many lines sit above the reading line.
    public var guideLine: Int = 0
    public init() {}
}

public struct Theme: Codable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var textColor: String
    public var backgroundColor: String
    public var backgroundOpacity: Double
    public var highlightColor: String

    public init(name: String, textColor: String, backgroundColor: String,
                backgroundOpacity: Double, highlightColor: String) {
        self.name = name; self.textColor = textColor; self.backgroundColor = backgroundColor
        self.backgroundOpacity = backgroundOpacity; self.highlightColor = highlightColor
    }

    public static let builtIn: [Theme] = [
        Theme(name: "Pure Black Notch", textColor: "#F2F2F2", backgroundColor: "#000000", backgroundOpacity: 1, highlightColor: "#FFD60A"),
        Theme(name: "Dark", textColor: "#E8E8ED", backgroundColor: "#1C1C1E", backgroundOpacity: 0.96, highlightColor: "#64D2FF"),
        Theme(name: "Light", textColor: "#111111", backgroundColor: "#FAFAFA", backgroundOpacity: 0.97, highlightColor: "#0A64D8"),
        Theme(name: "Transparent", textColor: "#FFFFFF", backgroundColor: "#000000", backgroundOpacity: 0.45, highlightColor: "#FFD60A"),
    ]

    public func apply(to look: inout Look) {
        look.textColor = textColor; look.backgroundColor = backgroundColor
        look.backgroundOpacity = backgroundOpacity; look.highlightColor = highlightColor
    }
}

/// Position and size on one particular display.
public struct DisplayProfile: Codable, Equatable {
    public var placement: Placement = .notch
    public var width: Double = 560
    public var height: Double = 0      // 0 = fit the chosen number of lines
    public var offsetX: Double = 0
    public var offsetY: Double = 0
    public var floatingX: Double?
    public var floatingY: Double?
    public var locked: Bool = false
    public init() {}
}

public struct ReadingProfile: Codable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var look: Look
    public var wpm: Double
    public var mode: ScrollMode
    public var countdown: Int
    public var privateMode: Bool
    public var width: Double

    public init(name: String, look: Look, wpm: Double, mode: ScrollMode, countdown: Int, privateMode: Bool, width: Double) {
        self.name = name; self.look = look; self.wpm = wpm; self.mode = mode
        self.countdown = countdown; self.privateMode = privateMode; self.width = width
    }

    public static var presets: [ReadingProfile] {
        var meeting = Look(); meeting.fontSize = 17; meeting.visibleLines = 3
        var recording = Look(); recording.fontSize = 21; recording.visibleLines = 3; recording.alignment = .center
        var presentation = Look(); presentation.fontSize = 30; presentation.visibleLines = 4; presentation.readingGuide = true
        return [
            ReadingProfile(name: "Meeting", look: meeting, wpm: 135, mode: .automatic, countdown: 0, privateMode: true, width: 460),
            ReadingProfile(name: "Recording", look: recording, wpm: 140, mode: .voice, countdown: 3, privateMode: false, width: 440),
            ReadingProfile(name: "Presentation", look: presentation, wpm: 125, mode: .automatic, countdown: 5, privateMode: true, width: 760),
        ]
    }
}

public struct AppSettings: Codable, Equatable {
    public var look = Look()
    public var appearance: AppAppearance = .system
    public var customThemes: [Theme] = []
    public var profiles: [ReadingProfile] = []

    public var mode: ScrollMode = .automatic
    public var wpm: Double = 140
    public var countdown: Int = 3
    public var shortPause: Double = 1
    public var normalPause: Double = 2
    public var longPause: Double = 4
    public var mirror: Bool = false
    public var showProgress: Bool = true
    public var distractionFree: Bool = false
    public var adaptSpeed: Bool = false
    public var collapseWhenStopped: Bool = false
    public var animationDuration: Double = 0.35

    public var sensitivity: Double = 0.6
    public var silenceDuration: Double = 0.8
    public var microphoneID: String = ""          // empty = system default
    public var allowServerRecognition: Bool = false

    public var displayID: String = ""             // empty = automatic
    public var displayProfiles: [String: DisplayProfile] = [:]
    public var showOnAllSpaces: Bool = true

    public var shortcuts: [String: Shortcut] = Shortcut.defaults
    public var shortcutsOnlyWhenVisible: Bool = true

    public var privateMode: Bool = false
    public var hideDockIcon: Bool = false
    public var onboarded: Bool = false
    public var defaultLanguage: String = "en-US"

    public init() {}

    public var pauseDurations: PauseDurations { .init(short: shortPause, normal: normalPause, long: longPause) }
}

public enum SettingsCodec {
    /// Decodes settings written by any version: missing keys take their default values.
    public static func decode(_ data: Data) throws -> AppSettings {
        let base = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings()))
        let stored = try JSONSerialization.jsonObject(with: data)
        guard var merged = base as? [String: Any], let saved = stored as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let defaults = merged
        for (key, value) in saved {
            if key == "look", let old = defaults[key] as? [String: Any], let new = value as? [String: Any] {
                merged[key] = old.merging(new) { _, n in n }
            } else {
                merged[key] = value
            }
        }
        return try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: merged))
    }
}

/// Atomic JSON persistence with a one-generation backup.
public struct FileStore {
    public let directory: URL
    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    public func write(_ data: Data, to name: String) throws {
        let target = url(name), backup = url(name + ".bak")
        if let old = try? Data(contentsOf: target), (try? JSONSerialization.jsonObject(with: old)) != nil {
            try? old.write(to: backup, options: .atomic)
        }
        try data.write(to: target, options: .atomic)
    }

    public func save<T: Encodable>(_ value: T, as name: String) throws {
        try write(JSONEncoder().encode(value), to: name)
    }

    /// Returns the decoded value, falling back to the backup if the main file is damaged.
    public func load<T>(_ name: String, decode: (Data) throws -> T) -> T? {
        for candidate in [name, name + ".bak"] {
            if let data = try? Data(contentsOf: url(candidate)) {
                if let value = try? decode(data) { return value }
                // Preserve the unreadable file for manual recovery.
                let kept = url(candidate + ".corrupt-\(Int(Date().timeIntervalSince1970))")
                try? data.write(to: kept)
            }
        }
        return nil
    }
}
