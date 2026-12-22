import AppKit
import SwiftUI

/// Home: what is playing on the left, what is coming up on the right.
struct HomeTab: View {
    @ObservedObject var model: HubModel

    var body: some View {
        HStack(spacing: 18) {
            PlayerView(model: model, music: model.music).frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(.white.opacity(0.14)).frame(width: 1).padding(.vertical, 6)
            AgendaView(calendar: model.calendar).frame(width: 300)
        }
    }
}

private struct PlayerView: View {
    @ObservedObject var model: HubModel
    @ObservedObject var music: MusicService

    var body: some View {
        let track = model.settings.showMusic ? music.track : nil
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                artwork
                VStack(alignment: .leading, spacing: 2) {
                    Text(track?.title ?? "Nothing playing").font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Text(track?.artist ?? music.problem ?? (model.settings.showMusic ? "Spotify or Apple Music" : "Music is turned off"))
                        .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                if track?.playing == true { Levels() }
            }
            if let track {
                progress(track)
                HStack {
                    control("list.bullet", "Open the player", 17) { music.openPlayer() }
                    Spacer()
                    control("backward.fill", "Previous track", 20) { music.send("previous track") }
                    control(track.playing ? "pause.fill" : "play.fill", "Play or pause", 28) { music.send("playpause") }
                    control("forward.fill", "Next track", 20) { music.send("next track") }
                    Spacer()
                    control("laptopcomputer", "Sound output", 17) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                    }
                }
            } else if model.settings.showMusic {
                HStack(spacing: 8) {
                    Button("Open Music") { open("com.apple.Music") }.ownsDoubleTap()
                    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil {
                        Button("Open Spotify") { open("com.spotify.client") }.ownsDoubleTap()
                    }
                }
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
    }

    private var artwork: some View {
        Group {
            if let image = music.artwork {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.1))
            }
        }
        .frame(width: 58, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    private func progress(_ track: MusicService.Track) -> some View {
        let done = track.duration > 0 ? min(1, track.position / track.duration) : 0
        return HStack(spacing: 10) {
            Text(clock(track.position))
            GeometryReader { space in
                Capsule().fill(.white.opacity(0.14))
                    .overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.55)).frame(width: space.size.width * done) }
                    .frame(height: 7)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { drag in
                        music.seek(to: track.duration * max(0, min(1, drag.location.x / space.size.width)))
                    })
            }
            .frame(height: 16)
            Text("−" + clock(max(0, track.duration - track.position)))
        }
        .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
    }

    private func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

    private func control(_ icon: String, _ label: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size)).frame(width: 46, height: 34) }.ownsDoubleTap()
            .buttonStyle(HoverStyle(shape: Capsule()))
            .help(label).accessibilityLabel(label)
    }

    private func open(_ bundle: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}

/// A still mark that something is playing.
private struct Levels: View {
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Array([16, 8, 12, 12, 6, 16].enumerated()), id: \.offset) { index, height in
                Capsule().fill(index < 3 ? Color.orange : Color.cyan).frame(width: 2.5, height: CGFloat(height))
            }
        }
        .opacity(0.8)
        .accessibilityHidden(true)
    }
}

private struct AgendaView: View {
    @ObservedObject var calendar: CalendarService

    var body: some View {
        if !calendar.allowed {
            VStack(spacing: 8) {
                Hint(calendar.refused ? "Calendar access is off." : "See what is coming up.")
                Button(calendar.refused ? "Open System Settings" : "Show my calendar") { calendar.connect() }.controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if calendar.events.isEmpty {
            Hint("Nothing else today or tomorrow.").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(calendar.events) { row($0) }
                }
            }
        }
    }

    private func row(_ event: CalendarService.Item) -> some View {
        Button {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
        } label: {
            HStack(spacing: 8) {
                Capsule().fill(event.color).frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(when(event)).font(.system(size: 11)).opacity(0.75)
                }
                .foregroundStyle(event.color)
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(event.color.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
        .ownsDoubleTap()
    }

    private func when(_ event: CalendarService.Item) -> String {
        let day = Calendar.current.isDateInToday(event.start) ? "" : "Tomorrow, "
        if event.allDay { return day + "All day" }
        return day + "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
    }
}
