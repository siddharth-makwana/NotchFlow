import Foundation

public struct WebLink: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var url: String
    public init(id: UUID = UUID(), name: String, url: String) {
        self.id = id; self.name = name; self.url = url
    }

    /// Adds https where no scheme was typed. Only web addresses are accepted.
    public static func normalise(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, host.contains(".") || host == "localhost" else { return nil }
        return url
    }
}

public struct HubSettings: Codable, Equatable {
    public var enabled = true
    /// Set after "open at login" has been switched on once, so a later "off" is respected.
    public var loginItemSet = false
    public var openOnHover = false
    public var links: [WebLink] = [
        WebLink(name: "Claude", url: "https://claude.ai"),
        WebLink(name: "Gmail", url: "https://mail.google.com"),
        WebLink(name: "GitHub", url: "https://github.com"),
    ]
    public var shelfEnabled = true
    public var shelfSeconds: Double = 60
    public var shelfClipboard = false
    public var gmailAddress = ""
    public var weatherCity = ""
    public var fahrenheit = false
    public var showMusic = true
    public var panelHeight: Double = Self.defaultPanelHeight
    /// AI NotchFlow keeps its own height and can be much shorter: an answer needs little room.
    public var assistantHeight: Double = Self.defaultPanelHeight
    public static let minimumAssistantHeight: Double = 120
    /// How far the open dashboard has been dragged from its place under the notch. Zero is home.
    public var panelOffsetX: Double = 0
    public var panelOffsetY: Double = 0
    /// AI NotchFlow answers with a model on this Mac unless a cloud one is chosen.
    public var assistantProvider = AssistantProvider.local
    /// The Ollama model to use. Empty lets NotchFlow choose one.
    public var localModel = ""
    public var claudeModel = CloudChat.defaultClaudeModel
    public var otherAddress = CloudChat.defaultOtherAddress
    public var otherModel = ""
    /// Providers whose API key is in the Keychain. A key itself is never written to a settings file.
    public var assistantKeys: [AssistantProvider] = []

    public var assistantBackend: AssistantBackend { backend(for: assistantProvider) }

    func backend(for provider: AssistantProvider) -> AssistantBackend {
        switch provider {
        case .local: return AssistantBackend(model: localModel)
        case .claude:
            return AssistantBackend(provider: .claude, model: claudeModel.trimmingCharacters(in: .whitespaces),
                                    address: CloudChat.claudeAddress)
        case .other:
            return AssistantBackend(provider: .other, model: otherModel.trimmingCharacters(in: .whitespaces), address: otherAddress)
        }
    }

    /// One line of the model menu on the AI NotchFlow screen.
    public struct ModelChoice: Equatable, Identifiable {
        public let provider: AssistantProvider
        /// For a model on this Mac, its name in Ollama.
        public let model: String
        public let title: String
        public let chosen: Bool
        public var id: String { provider.rawValue + " " + model }
    }

    /// Every chat model Ollama has on this Mac, then each cloud model that has a name and a saved key.
    public func modelChoices(local names: [String]) -> [ModelChoice] {
        let picked = AssistantText.pickModel(names, preferred: localModel)
        var choices = names.map {
            ModelChoice(provider: .local, model: $0, title: $0, chosen: assistantProvider == .local && $0 == picked)
        }
        if names.isEmpty {
            choices.append(ModelChoice(provider: .local, model: "", title: "Ollama, when it is running", chosen: assistantProvider == .local))
        }
        for provider in [AssistantProvider.claude, .other] where assistantKeys.contains(provider) {
            let model = backend(for: provider).model
            guard !model.isEmpty else { continue }
            choices.append(ModelChoice(provider: provider, model: model, title: "\(provider == .claude ? "Claude" : "Other") · \(model)",
                                       chosen: assistantProvider == provider))
        }
        return choices
    }

    public mutating func choose(_ choice: ModelChoice) {
        assistantProvider = choice.provider
        if choice.provider == .local, !choice.model.isEmpty { localModel = choice.model }
    }
    public static let defaultPanelHeight: Double = 334
    public static func clampHeight(_ height: Double, available: Double, minimum: Double = 210) -> Double {
        min(max(height, minimum), max(minimum, available))
    }
    public init() {}

    /// Decodes a file written by any version: missing keys take their default values.
    public static func decode(_ data: Data) throws -> HubSettings {
        let base = try JSONSerialization.jsonObject(with: JSONEncoder().encode(HubSettings()))
        guard let defaults = base as? [String: Any],
              let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let merged = defaults.merging(saved) { _, new in new }
        return try JSONDecoder().decode(HubSettings.self, from: JSONSerialization.data(withJSONObject: merged))
    }
}

/// Where the open dashboard sits once it has been dragged. The closed notch never moves.
public enum DashboardPlace {
    /// `home` moved by `offset` and kept on one of `screens`: its top edge never leaves the screen, and its sides
    /// and bottom may hang off only by `margin`, the clear space around the shell inside the window.
    public static func moved(_ home: CGRect, by offset: CGSize, margin: CGFloat, screens: [CGRect]) -> CGRect {
        guard offset != .zero else { return home }
        var frame = home.offsetBy(dx: offset.width, dy: offset.height)
        let top = CGPoint(x: frame.midX, y: frame.maxY - 1)
        func distance(_ screen: CGRect) -> CGFloat {
            hypot(max(screen.minX - top.x, 0, top.x - screen.maxX), max(screen.minY - top.y, 0, top.y - screen.maxY))
        }
        guard let screen = screens.min(by: { distance($0) < distance($1) }) else { return home }
        frame.origin.x = min(max(frame.minX, screen.minX - margin), screen.maxX + margin - frame.width)
        frame.origin.y = min(max(frame.minY, screen.minY - margin), screen.maxY - frame.height)
        return frame
    }

    /// A drag that ends this close to home goes home.
    public static func snapped(_ offset: CGSize) -> CGSize {
        abs(offset.width) < 14 && abs(offset.height) < 14 ? .zero : offset
    }
}

// MARK: - Screenshot shelf

public struct ShelfItem: Codable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public let added: Date
    public var pinned: Bool
    /// A copy the app made itself (clipboard shot), safe to delete on expiry.
    public let temporary: Bool
    public init(path: String, added: Date, pinned: Bool = false, temporary: Bool = false) {
        self.path = path; self.added = added; self.pinned = pinned; self.temporary = temporary
    }
}

public struct Shelf: Equatable {
    /// Newest first.
    public private(set) var items: [ShelfItem] = []
    public init() {}

    @discardableResult
    public mutating func add(_ item: ShelfItem) -> Bool {
        guard !items.contains(where: { $0.path == item.path }) else { return false }
        items.insert(item, at: 0)
        return true
    }

    /// Removes unpinned items older than `lifetime` and returns them.
    @discardableResult
    public mutating func expire(at now: Date, lifetime: Double, keeping: Set<String> = []) -> [ShelfItem] {
        let gone = items.filter { !$0.pinned && !keeping.contains($0.path) && now.timeIntervalSince($0.added) >= lifetime }
        items.removeAll { item in gone.contains(item) }
        return gone
    }

    public mutating func togglePin(_ path: String) {
        if let i = items.firstIndex(where: { $0.path == path }) { items[i].pinned.toggle() }
    }

    @discardableResult
    public mutating func remove(_ path: String) -> ShelfItem? {
        guard let i = items.firstIndex(where: { $0.path == path }) else { return nil }
        return items.remove(at: i)
    }
}

// MARK: - File actions

public enum FileKind: Equatable {
    case image, pdf, document, office, archive, other

    public static func of(_ url: URL) -> FileKind {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "webp", "avif", "bmp": return .image
        case "pdf": return .pdf
        case "docx", "doc", "rtf", "rtfd", "txt", "md", "html", "htm", "odt": return .document
        // Opened by Pages, Keynote or Numbers.
        case "pages", "key", "numbers", "ppt", "pptx", "xls", "xlsx", "csv": return .office
        case "zip": return .archive
        default: return .other
        }
    }
}

public enum FileAction: String, CaseIterable, Identifiable {
    case airdrop, zip, unzip, toPDF, combinePDF, toPNG, toJPEG, toHEIC, compress, halve
    case removeBackground, extractText, pdfToImages, splitPDF, hold
    public var id: String { rawValue }

    public func applies(to urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        let kinds = urls.map(FileKind.of)
        let all = { (allowed: [FileKind]) in kinds.allSatisfy(allowed.contains) }
        switch self {
        case .airdrop, .zip, .hold: return true
        case .unzip: return all([.archive])
        case .toPDF: return all([.image, .document, .office])
        case .combinePDF: return urls.count > 1 && all([.image, .pdf])
        case .toPNG: return all([.image]) && urls.contains { $0.pathExtension.lowercased() != "png" }
        case .toJPEG: return all([.image]) && urls.contains { !["jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
        case .toHEIC: return all([.image]) && urls.contains { $0.pathExtension.lowercased() != "heic" }
        case .compress: return all([.image, .pdf])
        case .halve, .removeBackground: return all([.image])
        case .extractText: return all([.image, .pdf, .document])
        case .pdfToImages, .splitPDF: return all([.pdf])
        }
    }
}

public enum OutputName {
    /// `folder/name.ext`, or `name 2.ext` and so on. Nothing is ever overwritten.
    public static func unique(_ name: String, ext: String, in folder: URL,
                              exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        func make(_ n: Int) -> URL {
            let base = folder.appendingPathComponent(n == 1 ? name : "\(name) \(n)")
            return ext.isEmpty ? base : base.appendingPathExtension(ext)
        }
        var n = 1
        while exists(make(n)) { n += 1 }
        return make(n)
    }
}

// MARK: - Claude limits

public struct ClaudeLimits: Equatable {
    public struct Window: Equatable {
        public let used: Double
        public let resets: Date
        public init(used: Double, resets: Date) { self.used = used; self.resets = resets }
        /// Percentage now: a window whose reset time has passed is empty again.
        public func current(at now: Date) -> Double { now >= resets ? 0 : min(100, max(0, used)) }
    }
    public var fiveHour: Window?
    public var sevenDay: Window?

    /// Parses the `rate_limits` object Claude Code gives its status line.
    public static func parse(_ data: Data) -> ClaudeLimits? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let limits = root["rate_limits"] as? [String: Any] ?? root
        func window(_ key: String) -> Window? {
            guard let w = limits[key] as? [String: Any],
                  let used = (w["used_percentage"] as? NSNumber)?.doubleValue,
                  let resets = (w["resets_at"] as? NSNumber)?.doubleValue else { return nil }
            return Window(used: used, resets: Date(timeIntervalSince1970: resets))
        }
        let result = ClaudeLimits(fiveHour: window("five_hour"), sevenDay: window("seven_day"))
        return result.fiveHour == nil && result.sevenDay == nil ? nil : result
    }
}

public enum StatusLineSetup {
    public enum Problem: Error, Equatable { case unreadable, alreadyHasStatusLine }

    /// Adds our status line to Claude Code's settings without replacing one the user already has.
    public static func install(into data: Data?, command: String) throws -> Data {
        var root = try object(data)
        if let existing = root["statusLine"] as? [String: Any], existing["command"] as? String != command {
            throw Problem.alreadyHasStatusLine
        }
        root["statusLine"] = ["type": "command", "command": command]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// Removes it again, only if it is still ours.
    public static func remove(from data: Data?, command: String) throws -> Data {
        var root = try object(data)
        if (root["statusLine"] as? [String: Any])?["command"] as? String == command { root["statusLine"] = nil }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func object(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty else { return [:] }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Problem.unreadable }
        return root
    }
}

// MARK: - Mail

public struct MailSummary: Equatable, Identifiable {
    public var id: String { uid }
    public let uid: String
    public let sender: String
    public let subject: String
    public let messageID: String
}

public enum IMAPParse {
    /// Quotes a value for an IMAP command. Line breaks would start a new command, so they are refused.
    public static func quoted(_ value: String) -> String? {
        // Compare scalars: Swift treats "\r\n" as a single Character.
        guard !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return nil }
        return "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public static func searchResult(_ response: String) -> [String] {
        for line in response.components(separatedBy: "\r\n") where line.hasPrefix("* SEARCH") {
            return line.dropFirst(8).split(separator: " ").map(String.init).filter { UInt64($0) != nil }
        }
        return []
    }

    /// Reads the header literals of a `UID FETCH … BODY.PEEK[HEADER.FIELDS (…)]` response.
    public static func fetchResult(_ data: Data) -> [MailSummary] {
        var results: [MailSummary] = []
        var index = data.startIndex
        let crlf = Data("\r\n".utf8)
        while index < data.endIndex, let lineEnd = data.range(of: crlf, in: index..<data.endIndex) {
            let line = String(decoding: data[index..<lineEnd.lowerBound], as: UTF8.self)
            index = lineEnd.upperBound
            guard line.hasSuffix("}"), let brace = line.lastIndex(of: "{"),
                  let length = Int(line[line.index(after: brace)..<line.index(before: line.endIndex)]),
                  length >= 0, length <= data.distance(from: index, to: data.endIndex) else { continue }
            let end = data.index(index, offsetBy: length)
            let headers = self.headers(String(decoding: data[index..<end], as: UTF8.self))
            index = end
            // The UID may be before or after the literal.
            let tailEnd = data.range(of: crlf, in: index..<data.endIndex)?.lowerBound ?? data.endIndex
            let around = line + " " + String(decoding: data[index..<tailEnd], as: UTF8.self)
            guard let match = around.range(of: #"UID (\d+)"#, options: .regularExpression) else { continue }
            let uid = String(around[match].dropFirst(4))
            var sender = decodeHeader(headers["from"] ?? "")
            if let angle = sender.firstIndex(of: "<") {
                let name = sender[..<angle].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                sender = name.isEmpty ? sender.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) : name
            }
            results.append(MailSummary(uid: uid, sender: sender,
                                       subject: decodeHeader(headers["subject"] ?? "(no subject)"),
                                       messageID: (headers["message-id"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "<> "))))
        }
        return results
    }

    static func headers(_ block: String) -> [String: String] {
        var result: [String: String] = [:]
        var key: String?
        for line in block.components(separatedBy: "\r\n") {
            if let first = line.first, first == " " || first == "\t" {
                if let key { result[key]! += " " + line.trimmingCharacters(in: .whitespaces) }
            } else if let colon = line.firstIndex(of: ":") {
                key = line[..<colon].lowercased()
                result[key!] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return result
    }

    /// RFC 2047 encoded words, e.g. `=?UTF-8?B?…?=`.
    public static func decodeHeader(_ value: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"=\?([^?]+)\?([bBqQ])\?([^?]*)\?="#) else { return value }
        let source = value as NSString
        var output = ""
        var last = 0
        var previousWasWord = false
        for match in regex.matches(in: value, range: NSRange(location: 0, length: source.length)) {
            let between = source.substring(with: NSRange(location: last, length: match.range.location - last))
            // Whitespace between two encoded words is not part of the text.
            if !(previousWasWord && between.trimmingCharacters(in: .whitespaces).isEmpty) { output += between }
            let charset = source.substring(with: match.range(at: 1)).split(separator: "*")[0]
            let mode = source.substring(with: match.range(at: 2)).uppercased()
            let text = source.substring(with: match.range(at: 3))
            var bytes = Data()
            if mode == "B" {
                bytes = Data(base64Encoded: text) ?? Data()
            } else {
                var i = text.utf8.makeIterator()
                while let c = i.next() {
                    if c == UInt8(ascii: "_") {
                        bytes.append(32)
                    } else if c == UInt8(ascii: "="), let a = i.next(), let b = i.next(),
                              let byte = UInt8(String(decoding: [a, b], as: UTF8.self), radix: 16) {
                        bytes.append(byte)
                    } else {
                        bytes.append(c)
                    }
                }
            }
            let cf = CFStringConvertIANACharSetNameToEncoding(String(charset) as CFString)
            let encoding = cf == kCFStringEncodingInvalidId ? String.Encoding.utf8
                : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            output += String(data: bytes, encoding: encoding) ?? String(decoding: bytes, as: UTF8.self)
            last = NSMaxRange(match.range)
            previousWasWord = true
        }
        return output + source.substring(from: last)
    }
}

// MARK: - Weather

public struct WeatherNow: Equatable {
    public let temperature: Double
    public let code: Int
    public let isDay: Bool

    public static func parse(_ data: Data) -> WeatherNow? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let temperature = (current["temperature_2m"] as? NSNumber)?.doubleValue,
              let code = (current["weather_code"] as? NSNumber)?.intValue else { return nil }
        return WeatherNow(temperature: temperature, code: code, isDay: (current["is_day"] as? NSNumber)?.boolValue ?? true)
    }

    /// WMO weather interpretation codes.
    public var summary: (text: String, symbol: String) {
        switch code {
        case 0: return ("Clear", isDay ? "sun.max.fill" : "moon.stars.fill")
        case 1, 2: return ("Partly cloudy", isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: return ("Overcast", "cloud.fill")
        case 45, 48: return ("Fog", "cloud.fog.fill")
        case 51...57: return ("Drizzle", "cloud.drizzle.fill")
        case 61...67, 80...82: return ("Rain", "cloud.rain.fill")
        case 71...77, 85, 86: return ("Snow", "cloud.snow.fill")
        case 95...99: return ("Thunderstorm", "cloud.bolt.rain.fill")
        default: return ("—", "cloud.fill")
        }
    }
}
