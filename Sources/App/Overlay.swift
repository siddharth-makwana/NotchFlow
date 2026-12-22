import AppKit
import SwiftUI

final class OverlayPanel: NSPanel {
    /// Sees each mouse press before any view does; true means it has been used up.
    var intercept: ((NSEvent) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, intercept?(event) == true { return }
        super.sendEvent(event)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// AppKit would otherwise push the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    var onHover: (Bool) -> Void = { _ in }
    private var tracking: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); onHover(true) }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); onHover(false) }
}

/// Geometry the overlay view needs but SwiftUI cannot work out itself.
final class OverlayGeometry: ObservableObject {
    @Published var notchSize: CGSize = .zero
    @Published var placement: Placement = .notch
    @Published var resizable = false
    /// The bottom edge can be dragged wherever the top is the fixed side.
    @Published var heightResizable = false
    /// Height of the strip above the text: the notch itself, or a slim header elsewhere.
    @Published var headerHeight: CGFloat = 26
}

final class OverlayController: NSObject, NSWindowDelegate {
    private unowned let model: AppModel
    let panel: OverlayPanel
    let geometry = OverlayGeometry()
    let textView = PrompterTextView(frame: .zero)
    private var hideToken = 0
    private var applying = false

    init(model: AppModel) {
        self.model = model
        panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 130),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.setAccessibilityLabel("NotchFlow teleprompter")

        textView.prompter = model.prompter
        let root = OverlayView(controller: self)
            .environmentObject(model).environmentObject(model.prompter).environmentObject(geometry)
        let host = OverlayHostingView(rootView: root)
        host.onHover = { [weak model] in model?.prompter.hovering = $0 }
        host.sizingOptions = []
        panel.contentView = host
        model.prompter.onVisualChange = { [weak self] in self?.update() }
    }

    var animationDuration: Double {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : model.settings.animationDuration
    }

    /// Repaints the text and runs the frame clock while playing.
    func update() {
        let prompter = model.prompter!
        textView.configure(document: prompter.document, version: prompter.documentVersion,
                           look: model.settings.look, mirrored: model.settings.mirror,
                           progress: prompter.engine.progress)
        if prompter.isPlaying && prompter.isVisible { textView.startClock() }
    }

    /// Re-applies position, size, privacy and Spaces behaviour.
    func refresh() {
        guard let display = model.displays.target(model.settings.displayID) else { return }
        let profile = model.displayProfile
        let look = model.settings.look
        var height = profile.height
        let automatic = height <= 0
        if automatic {
            height = Double(look.visibleLines) * Double(PrompterFont.lineHeight(for: look)) + 10
            if model.settings.showProgress && !model.settings.distractionFree { height += 12 }
        }
        // In notch mode the layout adds the notch height itself; elsewhere add room for the header.
        let notch = profile.placement == .notch ? display.geometry.notch : nil
        let header = notch?.height ?? (model.settings.distractionFree ? 10 : 26)
        if notch == nil && automatic { height += Double(header) }
        height += Double(OverlayView.dockSpace)
        let floatingOrigin = profile.floatingX.flatMap { x in profile.floatingY.map { CGPoint(x: x, y: $0) } }
        let shoulders = profile.placement == .notch ? Double(2 * OverlayView.shoulder) : 0
        let frame = OverlayLayout.frame(placement: profile.placement,
                                        size: CGSize(width: profile.width + shoulders, height: height),
                                        offset: CGPoint(x: profile.offsetX, y: profile.offsetY),
                                        floatingOrigin: floatingOrigin, screen: display.geometry)
        geometry.placement = profile.placement
        geometry.notchSize = notch?.size ?? .zero
        geometry.headerHeight = header
        geometry.resizable = profile.placement == .floating && !profile.locked
        geometry.heightResizable = !profile.locked && ![.bottomLeft, .bottomCenter, .bottomRight].contains(profile.placement)

        applying = true
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        applying = false
        panel.isMovableByWindowBackground = geometry.resizable
        panel.sharingType = model.settings.privateMode ? .none : .readOnly
        var behavior: NSWindow.CollectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        behavior.insert(model.settings.showOnAllSpaces ? .canJoinAllSpaces : .moveToActiveSpace)
        if model.settings.showOnAllSpaces { behavior.insert(.stationary) }
        panel.collectionBehavior = behavior
        update()
    }

    func show() {
        hideToken += 1
        let wasVisible = model.prompter.isVisible
        model.prompter.isVisible = true
        refresh()
        panel.orderFrontRegardless()
        if !wasVisible {
            model.registerShortcuts()
            DispatchQueue.main.async { [self] in
                guard model.prompter.isVisible else { return }
                withAnimation(.spring(response: animationDuration, dampingFraction: 0.86)) {
                    model.prompter.expanded = true
                }
                update()
            }
        }
    }

    func hide() {
        guard model.prompter.isVisible else { return }
        hideToken += 1
        let token = hideToken
        model.prompter.isVisible = false
        model.prompter.hovering = false
        textView.stopClock()
        model.registerShortcuts()
        withAnimation(.easeInOut(duration: animationDuration)) { model.prompter.expanded = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + animationDuration) { [weak self] in
            if token == self?.hideToken { self?.panel.orderOut(nil) }
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !applying, geometry.resizable else { return }
        var profile = model.displayProfile
        profile.floatingX = panel.frame.minX
        profile.floatingY = panel.frame.minY
        model.displayProfile = profile
    }

    /// Drag of the bottom edge: the top stays put and only the height changes.
    func resizeHeight(from start: NSRect, by deltaY: CGFloat) {
        var profile = model.displayProfile
        let dock = Double(OverlayView.dockSpace)
        // In notch placement the layout adds the notch height itself.
        profile.height = max(Double(OverlayLayout.minSize.height),
                             Double(start.height - deltaY - geometry.notchSize.height) - dock)
        if profile.placement == .floating {
            profile.floatingX = Double(start.minX)
            profile.floatingY = Double(start.maxY) - profile.height - dock
        }
        model.displayProfile = profile
        refresh()
    }

    /// Back to a height that fits the chosen number of lines.
    func resetHeight() {
        var profile = model.displayProfile
        profile.height = 0
        model.displayProfile = profile
        refresh()
    }

    /// Resize from the bottom-right handle, keeping the top-left corner fixed.
    func resize(from start: NSRect, by delta: CGSize) {
        var profile = model.displayProfile
        profile.width = max(Double(OverlayLayout.minSize.width), Double(start.width + delta.width))
        let dock = Double(OverlayView.dockSpace)
        profile.height = max(Double(OverlayLayout.minSize.height), Double(start.height - delta.height) - dock)
        profile.floatingX = Double(start.minX)
        profile.floatingY = Double(start.maxY) - profile.height - dock
        model.displayProfile = profile
        refresh()
    }
}

private struct BottomHandle: NSViewRepresentable {
    let controller: OverlayController

    final class Handle: NSView {
        weak var controller: OverlayController?
        private var start = NSRect.zero
        private var mouse = NSPoint.zero
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { controller?.resetHeight() }
            start = window?.frame ?? .zero
            mouse = NSEvent.mouseLocation
        }
        override func mouseDragged(with event: NSEvent) {
            controller?.resizeHeight(from: start, by: NSEvent.mouseLocation.y - mouse.y)
        }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.gray.setFill()
            NSBezierPath(roundedRect: NSRect(x: bounds.midX - 22, y: 3, width: 44, height: 4),
                         xRadius: 2, yRadius: 2).fill()
        }
    }

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.controller = controller
        view.toolTip = "Drag to change the height. Double-click to reset."
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.handle)
        view.setAccessibilityLabel("Resize prompter height")
        return view
    }
    func updateNSView(_ view: Handle, context: Context) {}
}

private struct ResizeHandle: NSViewRepresentable {
    let controller: OverlayController

    final class Handle: NSView {
        weak var controller: OverlayController?
        private var start = NSRect.zero
        private var mouse = NSPoint.zero
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            start = window?.frame ?? .zero
            mouse = NSEvent.mouseLocation
        }
        override func mouseDragged(with event: NSEvent) {
            let now = NSEvent.mouseLocation
            controller?.resize(from: start, by: CGSize(width: now.x - mouse.x, height: now.y - mouse.y))
        }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.gray.setStroke()
            for inset in [3.0, 7.0] {
                let line = NSBezierPath()
                line.move(to: NSPoint(x: inset, y: 2))
                line.line(to: NSPoint(x: bounds.width - 2, y: bounds.height - inset))
                line.stroke()
            }
        }
    }

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.controller = controller
        view.setAccessibilityLabel("Resize teleprompter")
        return view
    }
    func updateNSView(_ view: Handle, context: Context) {}
}

private struct LiveText: NSViewRepresentable {
    let view: PrompterTextView
    func makeNSView(context: Context) -> PrompterTextView { view }
    func updateNSView(_ view: PrompterTextView, context: Context) {}
}

/// The expanded notch: concave shoulders where it meets the top edge, round bottom corners.
struct NotchShape: Shape {
    var shoulder: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let s = min(shoulder, rect.width / 4, rect.height / 2)
        let r = min(radius, (rect.width - 2 * s) / 2, rect.height - s)
        let left = rect.minX + s, right = rect.maxX - s
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: left, y: rect.minY + s), control: CGPoint(x: left, y: rect.minY))
        p.addLine(to: CGPoint(x: left, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: left + r, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        p.addLine(to: CGPoint(x: right - r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - r), control: CGPoint(x: right, y: rect.maxY))
        p.addLine(to: CGPoint(x: right, y: rect.minY + s))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// The body of the panel, shared with the preview in Appearance.
/// With the glass finish it stays solid at the camera and thins out below.
struct PanelBackground: View {
    let shape: AnyShape
    let look: Look

    var body: some View {
        let color = Color(nsColor: NSColor(hex: look.backgroundColor))
        let base = look.backgroundOpacity
        shape
            .fill(LinearGradient(stops: [.init(color: color.opacity(base), location: 0),
                                         .init(color: color.opacity(base), location: 0.55),
                                         .init(color: color.opacity(look.glass ? base * 0.86 : base), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                if look.glass {
                    shape.stroke(LinearGradient(stops: [.init(color: .clear, location: 0.35),
                                                        .init(color: .white.opacity(0.10), location: 0.75),
                                                        .init(color: .white.opacity(0.34), location: 1)],
                                                startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
            }
    }
}

struct OverlayView: View {
    static let shoulder: CGFloat = 14
    /// Transparent space under the panel where the control dock appears.
    static let dockSpace: CGFloat = 48

    let controller: OverlayController
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var prompter: Prompter
    @EnvironmentObject var geometry: OverlayGeometry

    private var ink: Color { Color(nsColor: NSColor(hex: model.settings.look.textColor)) }
    private var showsDock: Bool { prompter.hovering && prompter.expanded && !model.settings.distractionFree }

    var body: some View {
        let look = model.settings.look
        let radius = CGFloat(look.cornerRadius)
        let attached = geometry.placement == .notch
        let shoulder = attached ? Self.shoulder : 0
        let shape = attached
            ? AnyShape(NotchShape(shoulder: shoulder, radius: radius))
            : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        let collapsed = geometry.notchSize == .zero
            ? CGSize(width: 180, height: 6)
            : CGSize(width: geometry.notchSize.width + 2 * shoulder, height: geometry.notchSize.height)

        GeometryReader { space in
            let body = CGSize(width: space.size.width, height: max(0, space.size.height - Self.dockSpace))
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    PanelBackground(shape: shape, look: look)
                        .frame(width: prompter.expanded ? body.width : collapsed.width,
                               height: prompter.expanded ? body.height : collapsed.height)

                    VStack(spacing: 0) {
                        header
                            .frame(height: geometry.headerHeight)
                        ZStack {
                            LiveText(view: controller.textView)
                                .opacity(prompter.countdown == nil ? 1 : 0.15)
                            if let number = prompter.countdown {
                                Text("\(number)")
                                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                                    .foregroundStyle(ink)
                                    .contentTransition(.numericText(countsDown: true))
                                    .accessibilityLabel("Starting in \(number)")
                            }
                        }
                        .padding(.top, 2)
                        footer
                    }
                    .padding(.bottom, 6)
                    .padding(.horizontal, shoulder)
                    .frame(width: body.width, height: body.height)
                    .opacity(prompter.expanded ? 1 : 0)
                    .offset(y: prompter.expanded ? 0 : -6)

                    if geometry.heightResizable && prompter.hovering {
                        BottomHandle(controller: controller)
                            .frame(width: 90, height: 14)
                            .frame(width: body.width, height: body.height, alignment: .bottom)
                    }

                    if geometry.resizable && prompter.hovering {
                        ResizeHandle(controller: controller)
                            .frame(width: 18, height: 18)
                            .frame(width: body.width, height: body.height, alignment: .bottomTrailing)
                            .offset(x: -6, y: -6)
                    }
                }
                .frame(width: body.width, height: body.height, alignment: .top)

                dock
                    .opacity(showsDock ? 1 : 0)
                    .scaleEffect(showsDock ? 1 : 0.92, anchor: .top)
                    .offset(y: showsDock ? 0 : -8)
                    .allowsHitTesting(showsDock)
                    .frame(width: body.width, height: Self.dockSpace)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: showsDock)
        .ignoresSafeArea()
    }

    /// Level with the camera: what is being read on the left, time left on the right.
    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if !model.settings.distractionFree {
                    Button { model.showDashboard() } label: {
                        Image(systemName: "house.fill").frame(width: 22, height: 20)
                            .background(ink.opacity(0.1), in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(.plain).help("Back to dashboard").accessibilityLabel("Back to dashboard")
                    if prompter.isPlaying && model.settings.mode != .automatic {
                        Image(systemName: prompter.speaking ? "waveform" : "mic.fill")
                            .foregroundStyle(prompter.speaking ? Color.green : ink.opacity(0.45))
                            .accessibilityLabel(prompter.speaking ? "Hearing speech" : "Listening")
                    }
                    Text(model.activeScript?.title ?? "")
                        .lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(ink.opacity(0.1), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: geometry.notchSize.width + 8)

            HStack(spacing: 6) {
                if model.settings.showProgress && !model.settings.distractionFree {
                    if prompter.hovering {
                        Text("\(Int((model.settings.mode == .follow ? prompter.measuredWPM : nil) ?? model.settings.wpm)) wpm")
                    }
                    Text(TimeText.format(prompter.document.remaining(from: prompter.shownProgress, wpm: model.settings.wpm)))
                        .accessibilityLabel("Time remaining")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
        .foregroundStyle(ink.opacity(0.7))
        .padding(.horizontal, 14)
    }

    @ViewBuilder private var footer: some View {
        if let message = prompter.message {
            Text(message).font(.system(size: 11)).foregroundStyle(.orange)
                .lineLimit(2).padding(.horizontal, 12)
        } else if model.settings.showProgress && !model.settings.distractionFree {
            let fraction = min(1, max(0, prompter.progressFraction))
            let hidden = geometry.heightResizable && prompter.hovering
            Capsule().fill(ink.opacity(0.14))
                .frame(width: 96, height: 3)
                .overlay(alignment: .leading) {
                    Capsule().fill(ink.opacity(0.7)).frame(width: max(3, 96 * fraction))
                }
                .frame(height: 12, alignment: .bottom)
                .opacity(hidden ? 0 : 1)
                .accessibilityElement()
                .accessibilityLabel("Reading progress")
                .accessibilityValue("\(Int(fraction * 100)) percent")
        }
    }

    /// Floating toolbar under the panel, shown while the pointer is over the prompter.
    private var dock: some View {
        HStack(spacing: 4) {
            button("house.fill", "Back to dashboard") { model.showDashboard() }
            button("doc.text.fill", "Scripts") { model.openMainWindow(.scripts) }
            separator
            button(prompter.isPlaying ? "pause.fill" : "play.fill", prompter.isPlaying ? "Pause" : "Start", lit: prompter.isPlaying) { prompter.toggle() }
            button("arrow.counterclockwise", "Restart") { prompter.restart() }
            button("backward.fill", "Move backward") { model.perform(.backward) }
            button("forward.fill", "Move forward") { model.perform(.forward) }
            separator
            button("tortoise.fill", "Slower") { model.perform(.slower) }
            button("hare.fill", "Faster") { model.perform(.faster) }
            separator
            button("mic.fill", "Voice activation", lit: model.settings.mode != .automatic) {
                model.settings.mode = model.settings.mode == .automatic ? .voice : .automatic
            }
            button("eye.slash.fill", "Private presenter notes", lit: model.settings.privateMode) { model.settings.privateMode.toggle() }
            button("gearshape.fill", "Settings") { model.openMainWindow(.appearance) }
            button("xmark", "Hide") { prompter.hide() }
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
        .background(.black.opacity(0.86), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
    }

    private var separator: some View {
        Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 16).padding(.horizontal, 2)
    }

    private func button(_ icon: String, _ label: String, lit: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(lit ? 1 : 0.82))
                .frame(width: 28, height: 28)
                .background(.white.opacity(lit ? 0.22 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}
