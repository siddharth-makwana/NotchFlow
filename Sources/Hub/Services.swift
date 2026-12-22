import AppKit
import IOKit.pwr_mgt

/// Holds a power assertion so the display and Mac do not idle-sleep.
final class KeepAwake: ObservableObject {
    @Published private(set) var isOn = false
    @Published private(set) var until: Date?
    private(set) var chosen: Double = 0
    private var assertion = IOPMAssertionID(0)
    private var timer: Timer?

    /// `seconds` of zero means until turned off.
    func start(seconds: Double) {
        stop()
        let status = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "NotchFlow keep awake" as CFString, &assertion)
        guard status == kIOReturnSuccess else { return }
        chosen = seconds
        isOn = true
        if seconds > 0 {
            until = Date().addingTimeInterval(seconds)
            let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.stop() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if isOn { IOPMAssertionRelease(assertion) }
        isOn = false
        until = nil
    }
}

private let webSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 12
    return URLSession(configuration: configuration)
}()

/// Current weather for a typed city, from Open-Meteo (no account or key).
final class WeatherService: ObservableObject {
    @Published private(set) var now: WeatherNow?
    @Published private(set) var place = ""
    @Published private(set) var problem: String?
    private var fetched = Date.distantPast
    private var key = ""

    /// Sample content for the self-test's snapshots.
    func preview(place: String, _ weather: WeatherNow) { self.place = place; now = weather }

    func refresh(city: String, fahrenheit: Bool) {
        let city = city.trimmingCharacters(in: .whitespaces)
        let wanted = "\(city)|\(fahrenheit)"
        if wanted != key { now = nil; problem = nil; fetched = .distantPast; key = wanted }
        guard !city.isEmpty, Date().timeIntervalSince(fetched) > 900 else { return }
        fetched = Date()
        var search = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        search.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "1")]
        get(search.url!) { [weak self] data in
            guard let self, self.key == wanted else { return }
            guard let data, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let match = (root["results"] as? [[String: Any]])?.first,
                  let latitude = match["latitude"] as? Double, let longitude = match["longitude"] as? Double else {
                return self.failed(data == nil ? "Weather is unreachable." : "City not found.")
            }
            var forecast = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            forecast.queryItems = [URLQueryItem(name: "latitude", value: String(latitude)),
                                   URLQueryItem(name: "longitude", value: String(longitude)),
                                   URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day")]
            if fahrenheit { forecast.queryItems?.append(URLQueryItem(name: "temperature_unit", value: "fahrenheit")) }
            self.get(forecast.url!) { data in
                guard self.key == wanted else { return }
                guard let data, let weather = WeatherNow.parse(data) else { return self.failed("Weather is unreachable.") }
                self.place = match["name"] as? String ?? city
                self.now = weather
                self.problem = nil
            }
        }
    }

    private func failed(_ text: String) {
        problem = text
        fetched = Date().addingTimeInterval(-840)   // try again in a minute
    }

    private func get(_ url: URL, then: @escaping (Data?) -> Void) {
        webSession.dataTask(with: url) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { then(ok ? data : nil) }
        }.resume()
    }
}

/// Spotify and Apple Music, through AppleScript. Only asks an app that is already running.
final class MusicService: ObservableObject {
    struct Track: Equatable {
        let title: String
        let artist: String
        let playing: Bool
        var position: Double = 0
        var duration: Double = 0
    }

    @Published private(set) var track: Track?
    @Published private(set) var problem: String?
    @Published private(set) var artwork: NSImage?
    private var artworkFor = ""
    private var player: String?
    private var busy = false
    private var last = Date.distantPast
    private let queue = DispatchQueue(label: "app.notchflow.music")

    private var runningPlayer: String? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if running.contains("com.spotify.client") { return "Spotify" }
        if running.contains("com.apple.Music") { return "Music" }
        return nil
    }

    /// Sample content for the self-test's snapshots.
    func preview(title: String, artist: String) { track = Track(title: title, artist: artist, playing: true, position: 63, duration: 204) }

    func refresh() {
        guard !busy, Date().timeIntervalSince(last) > 2.5 else { return }
        last = Date()
        guard let name = runningPlayer else { track = nil; player = nil; return }
        player = name
        // Spotify counts length in milliseconds and offers a picture address; Music hands over the picture.
        let length = name == "Spotify" ? "((duration of current track) div 1000)" : "((duration of current track) as integer)"
        let picture = name == "Spotify" ? "set art to artwork url of current track" : """
        set art to "/private/tmp/notchflow-art-" & (do shell script "id -u")
                set d to raw data of artwork 1 of current track
                set f to open for access (POSIX file art) with write permission
                set eof f to 0
                write d to f
                close access f
        """
        execute("""
        tell application "\(name)"
            if player state is stopped then return ""
            set art to ""
            try
                \(picture)
            end try
            return (player state as string) & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & ((player position) as integer) & linefeed & \(length) & linefeed & art
        end tell
        """)
    }

    func send(_ command: String) {
        guard let player, runningPlayer == player else { return }
        execute("tell application \"\(player)\" to \(command)")
        last = .distantPast
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh() }
    }

    func seek(to seconds: Double) { send("set player position to \(Int(seconds))") }

    func openPlayer() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player == "Spotify" ? "com.spotify.client" : "com.apple.Music") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func loadArtwork(_ source: String, for song: String) {
        guard song != artworkFor else { return }
        artworkFor = song
        artwork = nil
        if source.hasPrefix("/") {
            artwork = NSImage(contentsOfFile: source)
        } else if let url = URL(string: source), url.scheme == "https" {
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                DispatchQueue.main.async { if self?.artworkFor == song { self?.artwork = data.flatMap(NSImage.init(data:)) } }
            }.resume()
        }
    }

    private func execute(_ script: String) {
        busy = true
        queue.async { [weak self] in
            let process = Process(), output = Pipe(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = output
            process.standardError = errors
            try? process.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let error = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if error.contains("-1743") {
                    self.problem = "Allow NotchFlow under Privacy & Security → Automation."
                    self.track = nil
                    return
                }
                self.problem = nil
                let lines = text.components(separatedBy: "\n")
                if lines.count >= 3 {
                    self.track = Track(title: lines[1], artist: lines[2], playing: lines[0] == "playing",
                                       position: lines.count > 3 ? Double(lines[3]) ?? 0 : 0,
                                       duration: lines.count > 4 ? Double(lines[4]) ?? 0 : 0)
                    self.loadArtwork(lines.count > 5 ? lines[5] : "", for: lines[1] + lines[2])
                } else if script.contains("player state") {
                    self.track = nil
                }
            }
        }
    }
}

/// Claude usage figures, as saved by the status line script.
final class ClaudeService: ObservableObject {
    @Published private(set) var limits: ClaudeLimits?
    @Published private(set) var updated: Date?
    @Published private(set) var connected = false
    let file: URL
    let script: URL
    private let settingsFile: URL

    init(directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        file = directory.appendingPathComponent("claude-limits.json")
        script = directory.appendingPathComponent("claude-statusline.sh")
        settingsFile = home.appendingPathComponent(".claude/settings.json")
        reload()
    }

    var command: String { "'" + script.path.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    func reload() {
        limits = (try? Data(contentsOf: file)).flatMap(ClaudeLimits.parse)
        updated = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let settings = (try? Data(contentsOf: settingsFile)).flatMap {
            (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any]
        }
        connected = (settings?["statusLine"] as? [String: Any])?["command"] as? String == command
    }

    /// Keeps only the usage figures from what Claude Code passes in; paths and session details are dropped.
    func writeScript() throws {
        let target = "'" + file.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let text = """
        #!/bin/sh
        # Written by NotchFlow. Saves Claude Code's usage limits so the notch can show them.
        out=\(target)
        in=$(mktemp) || exit 0
        cat > "$in"
        if plutil -extract rate_limits json -o "$in.limits" "$in" 2>/dev/null; then
          mv -f "$in.limits" "$out"
          five=$(plutil -extract five_hour.used_percentage raw -o - "$out" 2>/dev/null)
          week=$(plutil -extract seven_day.used_percentage raw -o - "$out" 2>/dev/null)
          printf '5h %.0f%% · 7d %.0f%%' "${five:-0}" "${week:-0}"
        fi
        rm -f "$in" "$in.limits"

        """
        try text.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    /// Changes Claude Code's settings. Only ever called from the user's own button press.
    func setConnected(_ on: Bool) -> String? {
        do {
            let current = FileManager.default.fileExists(atPath: settingsFile.path) ? try Data(contentsOf: settingsFile) : nil
            if on { try writeScript() }
            let next = on ? try StatusLineSetup.install(into: current, command: command)
                          : try StatusLineSetup.remove(from: current, command: command)
            try FileManager.default.createDirectory(at: settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let current {
                try current.write(to: settingsFile.appendingPathExtension("notchflow-backup"), options: .atomic)
            }
            try next.write(to: settingsFile, options: .atomic)
            reload()
            return nil
        } catch StatusLineSetup.Problem.alreadyHasStatusLine {
            return "Claude Code already has a status line. NotchFlow will not replace it."
        } catch StatusLineSetup.Problem.unreadable {
            return "~/.claude/settings.json is not valid JSON, so it was left alone."
        } catch {
            return error.localizedDescription
        }
    }
}

/// Website icons, fetched from each site itself.
final class FaviconStore: ObservableObject {
    @Published private var images: [String: NSImage] = [:]
    private var tried: Set<String> = []

    func image(for link: WebLink, fetch: Bool) -> NSImage? {
        guard let url = WebLink.normalise(link.url), let host = url.host else { return nil }
        if let image = images[host] { return image }
        if fetch, !tried.contains(host), let icon = URL(string: "https://\(host)/favicon.ico") {
            tried.insert(host)
            webSession.dataTask(with: icon) { [weak self] data, response, _ in
                guard (response as? HTTPURLResponse)?.statusCode == 200, let data, data.count < 1_000_000,
                      let image = NSImage(data: data), image.isValid else { return }
                DispatchQueue.main.async { self?.images[host] = image }
            }.resume()
        }
        return nil
    }
}
