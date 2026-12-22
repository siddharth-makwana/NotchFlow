import SwiftUI
import UniformTypeIdentifiers

private let ink = Color.white

struct HubView: View {
    @ObservedObject var model: HubModel
    @ObservedObject var controller: HubPanelController
    @State private var dragOver = false

    var body: some View {
        GeometryReader { space in
            if model.expanded {
                open(space.size)
            } else {
                closed
            }
        }
        .ignoresSafeArea()
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { dragOver }, set: { over in
            dragOver = over
            // A file dragged to the notch opens the drop actions.
            if over, !controller.draggingOut, !model.expanded || model.tab == .home { controller.open(.drop) }
        })) { providers in
            guard !controller.draggingOut else { return false }
            loadFileURLs(providers) { urls in
                controller.open(.drop)
                model.dropped = urls
            }
            return true
        }
        .environment(\.colorScheme, .dark)
    }

    /// Looks like the notch itself, with a count of waiting screenshots beside the camera.
    private var closed: some View {
        ZStack(alignment: .trailing) {
            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                .fill(.black.opacity(controller.hasNotch ? 1 : 0.85))
            ListeningDot(assistant: model.assistant).frame(maxWidth: .infinity, alignment: .leading)
            if !model.shelf.items.isEmpty && controller.hasNotch {
                Label("\(model.shelf.items.count)", systemImage: "photo.stack")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(ink.opacity(0.85))
                    .frame(width: 34)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAction { controller.openFromNotch() }
        .accessibilityLabel("Open dashboard")
        .accessibilityAddTraits(.isButton)
    }

    private func open(_ size: CGSize) -> some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: Style.shellRadius, bottomTrailingRadius: Style.shellRadius,
                                           style: .continuous)
        let header = controller.hasNotch ? controller.notch.height : 26
        let margin = HubPanelController.margin
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 2) {
                    tabButton(.home, "house.fill", "Dashboard")
                    tabButton(.shelf, "photo.stack.fill", "Screenshots")
                    tabButton(.drop, "tray.and.arrow.down.fill", "Actions")
                    if let message = model.message {
                        Text(message).font(.system(size: 10)).foregroundStyle(.yellow).lineLimit(1).padding(.leading, 4)
                    }
                    Spacer(minLength: 0)
                }
                // Nothing may sit behind the camera.
                Color.clear.frame(width: controller.notch.width + 16)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button { model.openTeleprompter() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "text.alignleft").font(.system(size: 11, weight: .semibold))
                            Text("Prompter").font(.system(size: 11, weight: .semibold)).fixedSize()
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                    }
                    .buttonStyle(HoverStyle(shape: Capsule(), rest: 0.14))
                    .help("Open the teleprompter").accessibilityLabel("Open the teleprompter")
                    tabButton(.assistant, "sparkles", "AI NotchFlow", alwaysLabelled: true)
                    HubStatus(model: model, weather: model.weather, awake: model.awake)
                    iconButton("gearshape.fill", "Dashboard settings") { controller.close(); model.showSettings() }
                    iconButton("chevron.up", "Close") { controller.close() }
                }
            }
            .frame(height: header)
            .padding(.horizontal, 14)
            Group {
                switch model.tab {
                case .home: HomeTab(model: model)
                case .shelf: ShelfTab(model: model, controller: controller)
                case .drop: DropTab(model: model)
                case .assistant: AssistantTab(assistant: model.assistant) { model.assistant.start(language: model.speechLanguage) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 18)
        }
        .frame(width: size.width - margin * 2, height: size.height - margin)
        .overlay(alignment: .bottom) {
            HubResizeHandle(controller: controller).frame(width: 260, height: 18)
        }
        .clipped()
        .contentShape(shape)
        .background(.black, in: shape)
        .clipShape(shape)
        .background(shape.fill(.black).shadow(color: .black.opacity(0.45), radius: 16, y: 10))
        .frame(width: size.width, height: size.height, alignment: .top)
        .foregroundStyle(ink)
    }

    private func tabButton(_ tab: HubTab, _ icon: String, _ label: String, alwaysLabelled: Bool = false) -> some View {
        let selected = model.tab == tab
        return Button { model.tab = tab } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                if selected || alwaysLabelled { Text(label).font(.system(size: 11, weight: .semibold)).fixedSize() }
            }
            .foregroundStyle(selected ? .black : .white)
            .padding(.horizontal, 10)
            .frame(height: 24)
        }
        .buttonStyle(HoverStyle(shape: Capsule(), rest: alwaysLabelled ? 0.14 : 0, selected: selected))
        .help(label).accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium)).frame(width: 26, height: 24)
        }
        .buttonStyle(HoverStyle(shape: Capsule()))
        .help(label).accessibilityLabel(label)
    }
}

private struct ListeningDot: View {
    @ObservedObject var assistant: AssistantService
    var body: some View {
        if assistant.listening {
            Circle().fill(.red).frame(width: 8, height: 8).padding(.leading, 13)
                .accessibilityLabel("AI NotchFlow is listening")
        }
    }
}

private struct HubStatus: View {
    @ObservedObject var model: HubModel
    @ObservedObject var weather: WeatherService
    @ObservedObject var awake: KeepAwake

    var body: some View {
        if awake.isOn {
            Image(systemName: "cup.and.saucer.fill").foregroundStyle(.orange).accessibilityLabel("Keeping the Mac awake")
        }
        if let now = weather.now {
            Label("\(Int(now.temperature.rounded()))°", systemImage: now.summary.symbol)
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 12, weight: .semibold))
                .fixedSize()
        }
    }
}

private struct HomeTab: View {
    @ObservedObject var model: HubModel

    var body: some View {
        GeometryReader { space in
          ScrollView(showsIndicators: space.size.height < 302) {
            VStack(spacing: Style.gap) {
            HStack(spacing: Style.gap) {
                ClaudeCard(service: model.claude) { model.showSettings() }
                LinksCard(model: model, icons: model.icons)
                MailCard(model: model, mail: model.mail)
            }
            .frame(height: 174)
            HStack(spacing: Style.gap) {
                MusicCard(model: model, music: model.music)
                WeatherCard(model: model, weather: model.weather)
                AwakeCard(awake: model.awake)
            }
        }
            .frame(height: max(space.size.height, 302))
          }
        }
    }
}

private struct ClaudeCard: View {
    @ObservedObject var service: ClaudeService
    let setUp: () -> Void

    var body: some View {
        Card(title: "Claude limits", icon: "gauge.with.needle.fill", tint: .orange) {
            if let limits = service.limits {
                bar("5 hours", limits.fiveHour)
                bar("7 days", limits.sevenDay)
                if let updated = service.updated {
                    Text("Updated \(updated, format: .relative(presentation: .named))")
                        .font(.system(size: 9)).foregroundStyle(.tertiary)
                }
            } else {
                Hint(service.connected ? "Send a message in Claude Code and the figures appear." : "See your usage here.")
                HStack(spacing: 6) {
                    if !service.connected { Button("Connect…") { setUp() } }
                    Button("Usage page") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!) }
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder private func bar(_ label: String, _ window: ClaudeLimits.Window?) -> some View {
        if let window {
            let used = window.current(at: Date())
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(label).font(.system(size: 11, weight: .medium))
                    if window.resets > Date() {
                        Text("resets \(window.resets, format: .dateTime.weekday(.abbreviated).hour().minute())")
                            .font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("\(Int(used.rounded()))%").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                }
                Capsule().fill(.white.opacity(0.12)).frame(height: 6)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill((used > 85 ? Color.red : used > 60 ? .orange : .blue).gradient)
                                .frame(width: max(used > 0 ? 6 : 0, g.size.width * used / 100))
                        }
                    }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct LinksCard: View {
    @ObservedObject var model: HubModel
    @ObservedObject var icons: FaviconStore

    var body: some View {
        Card(title: "Shortcuts", icon: "link", tint: .blue) {
            if model.settings.links.isEmpty {
                Hint("Open your favourite sites from here.")
                Button("Add a website…") { model.showSettings() }.controlSize(.small)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 4) {
                        ForEach(model.settings.links) { link in tile(link) }
                        addTile
                    }
                }
            }
        }
    }

    private var addTile: some View {
        Button { model.showSettings() } label: {
            VStack(spacing: 3) {
                Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text("Add").font(.system(size: 9)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
        }
        .buttonStyle(HoverStyle(shape: Style.tile))
        .help("Add a website").accessibilityLabel("Add a website")
    }

    private func tile(_ link: WebLink) -> some View {
        Button {
            if let url = WebLink.normalise(link.url) { NSWorkspace.shared.open(url) }
        } label: {
            VStack(spacing: 3) {
                Group {
                    if let image = icons.image(for: link, fetch: !model.testing) {
                        Image(nsImage: image).resizable().scaledToFit().padding(5)
                    } else {
                        Text(String(link.name.prefix(1)).uppercased()).font(.system(size: 15, weight: .semibold))
                    }
                }
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(link.name).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
        }
        .buttonStyle(HoverStyle(shape: Style.tile))
        .help(link.url).accessibilityLabel("Open \(link.name)")
    }
}

private struct MailCard: View {
    @ObservedObject var model: HubModel
    @ObservedObject var mail: MailService

    var body: some View {
        Card(title: mail.unread.map { "Mail · \($0) unread" } ?? "Mail", icon: "envelope.fill", tint: .cyan) {
            if model.settings.gmailAddress.isEmpty {
                Hint("Unread senders and subjects appear here.")
                Button("Connect Gmail…") { model.showSettings() }.controlSize(.small)
            } else if let problem = mail.problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(5)
            } else if mail.messages.isEmpty {
                Hint(mail.unread == 0 ? "No unread mail." : "Checking…")
            } else {
                VStack(spacing: 2) {
                    ForEach(mail.messages.prefix(3)) { message in row(message) }
                }
                .padding(.horizontal, -6)
            }
        }
    }

    private func row(_ message: MailSummary) -> some View {
        Button { NSWorkspace.shared.open(MailService.link(to: message, account: model.settings.gmailAddress)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(message.sender).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(message.subject).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
        }
        .buttonStyle(HoverStyle(shape: RoundedRectangle(cornerRadius: 8, style: .continuous)))
    }
}

private struct MusicCard: View {
    @ObservedObject var model: HubModel
    @ObservedObject var music: MusicService

    var body: some View {
        Card(title: "Music", icon: "music.note", tint: .pink) {
            if !model.settings.showMusic {
                Hint("Turned off.")
            } else if let track = music.track {
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(track.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 12) {
                    control("backward.fill", "Previous track", "previous track")
                    control(track.playing ? "pause.fill" : "play.fill", "Play or pause", "playpause")
                    control("forward.fill", "Next track", "next track")
                }
                .frame(maxWidth: .infinity)
            } else {
                Hint(music.problem ?? "Nothing playing in Spotify or Music.")
            }
        }
    }

    private func control(_ icon: String, _ label: String, _ command: String) -> some View {
        Button { music.send(command) } label: { Image(systemName: icon).font(.system(size: 14)).frame(width: 32, height: 26) }
            .buttonStyle(HoverStyle(shape: Capsule()))
            .help(label).accessibilityLabel(label)
    }
}

private struct WeatherCard: View {
    @ObservedObject var model: HubModel
    @ObservedObject var weather: WeatherService

    var body: some View {
        Card(title: weather.now == nil ? "Weather" : weather.place, icon: "location.fill", tint: .teal) {
            if let now = weather.now {
                HStack(spacing: 10) {
                    Image(systemName: now.summary.symbol).symbolRenderingMode(.multicolor).font(.system(size: 30))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(Int(now.temperature.rounded()))°\(model.settings.fahrenheit ? "F" : "C")")
                            .font(.system(size: 24, weight: .medium))
                        Text(now.summary.text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Text("Weather data by Open-Meteo.com").font(.system(size: 8)).foregroundStyle(.tertiary)
            } else {
                Hint(weather.problem ?? (model.settings.weatherCity.isEmpty ? "See the weather where you are." : "Loading…"))
                if model.settings.weatherCity.isEmpty || weather.problem != nil {
                    Button("Choose city…") { model.showSettings() }.controlSize(.small)
                }
            }
        }
    }
}

private struct AwakeCard: View {
    @ObservedObject var awake: KeepAwake

    var body: some View {
        Card(title: "Keep Mac awake", icon: "cup.and.saucer.fill", tint: .brown) {
            HStack(spacing: 4) {
                choice("30 min", 1800)
                choice("1 hour", 3600)
                choice("Always", 0)
            }
            if awake.isOn {
                HStack {
                    if let until = awake.until {
                        Text("Until \(until, format: .dateTime.hour().minute())")
                    } else {
                        Text("Until you turn it off")
                    }
                    Spacer()
                    Button("Turn off") { awake.stop() }.controlSize(.small)
                }
                .font(.system(size: 11))
            } else {
                Text("The display stays on. Closing the lid still sleeps.")
                    .font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
    }

    private func choice(_ label: String, _ seconds: Double) -> some View {
        let selected = awake.isOn && awake.chosen == seconds
        return Button { awake.start(seconds: seconds) } label: {
            Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 26)
        }
        .foregroundStyle(selected ? .black : .white)
        .buttonStyle(HoverStyle(shape: Capsule(), rest: 0.14, selected: selected))
        .accessibilityLabel("Keep awake: \(label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ShelfTab: View {
    @ObservedObject var model: HubModel
    @ObservedObject var controller: HubPanelController

    var body: some View {
        VStack(spacing: 6) {
            if model.shelf.items.isEmpty {
                Spacer()
                Image(systemName: "photo.stack").font(.system(size: 30)).foregroundStyle(ink.opacity(0.35))
                Text(model.shelfProblem ?? (model.settings.shelfEnabled
                     ? "Take a screenshot. It appears here for \(Int(model.settings.shelfSeconds)) seconds,\nonce the corner preview has gone."
                     : "The screenshot shelf is turned off."))
                    .font(.system(size: 11)).foregroundStyle(ink.opacity(0.55)).multilineTextAlignment(.center)
                if model.settings.shelfEnabled {
                    Button("Open Screenshot") {
                        controller.close()
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"))
                    }
                    .controlSize(.small)
                    .help("Under Options you can turn off the floating thumbnail so shots arrive at once.")
                } else {
                    Button("Turn on…") { model.showSettings() }.controlSize(.small)
                }
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: Style.gap)], spacing: Style.gap) {
                        ForEach(model.shelf.items) { item in tile(item) }
                    }
                    .padding(2)
                }
                HStack {
                    Button(model.selection.count == model.shelf.items.count ? "Deselect all" : "Select all") {
                        model.selection = model.selection.count == model.shelf.items.count
                            ? [] : Set(model.shelf.items.map(\.path))
                    }
                    Text(model.selection.isEmpty ? "Tick shots to combine them · click copies · drag into any app"
                         : "\(model.selection.count) selected, pages in the order taken")
                        .font(.system(size: 10)).foregroundStyle(ink.opacity(0.4)).lineLimit(1)
                    Spacer()
                    if !model.selection.isEmpty {
                        Button("Copy") { model.copy(model.selectedURLs) }
                        Button("More…") { model.offer(model.selectedURLs) }
                        Button { model.makePDF() } label: {
                            Label(model.selection.count > 1 ? "Combine into one PDF" : "Save as PDF", systemImage: "doc.on.doc.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canMakePDF)
                    }
                    Button("Clear all") { model.clearShelf() }
                }
                .controlSize(.small)
            }
        }
    }

    private func tile(_ item: ShelfItem) -> some View {
        let url = URL(fileURLWithPath: item.path)
        let selected = model.selection.contains(item.path)
        return VStack(spacing: 2) {
            DraggableThumbnail(path: item.path, model: model, controller: controller)
                .frame(height: 84)
                .frame(maxWidth: .infinity)
                .background(ink.opacity(selected ? 0.22 : 0.08), in: Style.tile)
                .overlay(Style.tile.strokeBorder(selected ? Color.accentColor : ink.opacity(0.08), lineWidth: selected ? 2 : 0.5))
            HStack(spacing: 6) {
                small(selected ? "checkmark.circle.fill" : "circle", selected ? "Deselect" : "Select") {
                    model.toggleSelection(item.path)
                }
                TimelineView(.periodic(from: item.added, by: 1)) { context in
                    Text(selected ? "Picked" : item.pinned ? "Pinned"
                         : "\(max(0, Int(model.settings.shelfSeconds - context.date.timeIntervalSince(item.added))))s")
                        .monospacedDigit().foregroundStyle(ink.opacity(0.5))
                }
                Spacer(minLength: 0)
                small(item.pinned ? "pin.fill" : "pin", "Keep longer") { model.shelf.togglePin(item.path) }
                if FileAction.toPDF.applies(to: [url]) {
                    small("doc.richtext", "Save this one as PDF") { model.run(.toPDF, on: [url]) }
                }
                small("xmark", "Remove from shelf") { model.removeFromShelf(item.path) }
            }
            .font(.system(size: 10))
        }
        .help(url.lastPathComponent)
    }

    private func small(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 20, height: 20) }
            .buttonStyle(HoverStyle(shape: Circle())).help(label).accessibilityLabel(label)
    }
}

extension FileAction {
    var title: (name: String, detail: String, icon: String) {
        switch self {
        case .airdrop: return ("AirDrop", "Send nearby", "airplayaudio")
        case .zip: return ("Zip", "Compress", "archivebox")
        case .unzip: return ("Unzip", "Extract", "archivebox.circle")
        case .toPDF: return ("PDF", "Convert", "doc.richtext")
        case .combinePDF: return ("Combine", "One PDF", "doc.on.doc")
        case .toPNG: return ("PNG", "Convert", "photo")
        case .toJPEG: return ("JPEG", "Convert", "photo.fill")
        case .toHEIC: return ("HEIC", "Convert", "photo.badge.arrow.down")
        case .compress: return ("Compress", "Smaller file", "arrow.down.right.and.arrow.up.left")
        case .halve: return ("Half size", "Resize", "square.resize.down")
        case .removeBackground: return ("Cut out", "No background", "person.crop.rectangle")
        case .extractText: return ("Text", "Copy text", "text.viewfinder")
        case .pdfToImages: return ("Images", "Page per PNG", "rectangle.stack")
        case .splitPDF: return ("Split", "One per page", "square.split.2x1")
        case .hold: return ("Shelf", "Hold files", "tray.and.arrow.down")
        }
    }
}

private struct DropTab: View {
    @ObservedObject var model: HubModel
    private static let quick: [FileAction] = [.airdrop, .zip, .toPDF, .toPNG, .toJPEG, .hold]

    var body: some View {
        VStack(spacing: 10) {
            if model.dropped.isEmpty {
                HStack(spacing: Style.gap) {
                    ForEach(Self.quick) { action in DropTile(action: action, model: model) }
                }
                HStack {
                    Text("Drag files onto an action, or click one to choose.")
                        .font(.system(size: 10)).foregroundStyle(ink.opacity(0.4))
                    Spacer()
                    Button("Choose files…") { model.chooseFiles(for: nil) }.controlSize(.small)
                }
            } else {
                HStack {
                    Text(model.dropped.count == 1 ? model.dropped[0].lastPathComponent : "\(model.dropped.count) files")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Button("Clear") { model.dropped = [] }.controlSize(.small)
                }
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                        ForEach(FileAction.allCases.filter { $0.applies(to: model.dropped) }) { action in
                            Button { model.run(action, on: model.dropped) } label: { ActionLabel(action: action) }
                                .buttonStyle(HoverStyle(shape: Style.tile, rest: 0.075))
                        }
                    }
                }
                Text("Results are saved next to the originals. Nothing is overwritten.")
                    .font(.system(size: 10)).foregroundStyle(ink.opacity(0.4))
            }
        }
    }
}

private struct ActionLabel: View {
    let action: FileAction
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: action.title.icon).font(.system(size: 22)).symbolRenderingMode(.hierarchical).frame(height: 28)
            Text(action.title.name).font(.system(size: 11, weight: .semibold))
            Text(action.title.detail).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

private struct DropTile: View {
    let action: FileAction
    @ObservedObject var model: HubModel
    @State private var over = false

    var body: some View {
        Button { model.chooseFiles(for: action) } label: {
            ActionLabel(action: action).frame(maxHeight: .infinity)
        }
            .buttonStyle(.plain)
            .help("Drop files here, or click to choose them")
            .background(over ? Color.accentColor.opacity(0.45) : ink.opacity(0.075), in: Style.card)
            .overlay(Style.card.strokeBorder(over ? Color.accentColor : ink.opacity(0.08), lineWidth: over ? 1.5 : 0.5))
            .onDrop(of: [.fileURL], isTargeted: $over) { providers in
                loadFileURLs(providers) { urls in
                    if action.applies(to: urls) {
                        model.run(action, on: urls)
                    } else {
                        model.dropped = urls
                        model.flash("\(action.title.name) does not fit these files.")
                    }
                }
                return true
            }
    }
}
