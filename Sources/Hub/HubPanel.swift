import AppKit
import SwiftUI
import UniformTypeIdentifiers

private final class HubHostingView<Content: View>: NSHostingView<Content> {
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

/// One window that is exactly the notch while closed and the dashboard while open.
final class HubPanelController: ObservableObject {
    static let openWidth: CGFloat = 880
    /// How long the panel stays after the pointer leaves it.
    static let lingerSeconds: TimeInterval = 10
    /// Clear space around the open shell for its shadow.
    static let margin: CGFloat = 30
    /// Room under the shell for the floating tabs.
    static let tabsHeight: CGFloat = 46

    @Published private(set) var notch = CGSize(width: 180, height: 4)
    private(set) var hasNotch = false
    let panel: OverlayPanel
    var draggingOut = false
    var resizing = false
    private(set) var moving = false
    /// The offset while a drag is under way; it is written to the settings when the drag ends.
    private var liveOffset: CGSize?
    private var moveStart = CGSize.zero
    private unowned let model: HubModel
    private var hiddenForPrompter = false
    /// Which frame the window should have. Set at once, ahead of the animated `model.expanded`.
    private var isOpen = false
    private var watch: Timer?
    private var outsideSince: Date?
    private var holdUntilEntered = false
    private var lastTap: (time: TimeInterval, point: NSPoint)?
    private var observer: NSObjectProtocol?

    init(model: HubModel) {
        self.model = model
        panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 180, height: 32),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityLabel("NotchFlow dashboard")
        let host = HubHostingView(rootView: HubView(model: model, controller: self))
        host.sizingOptions = []
        host.onHover = { [weak self] in self?.hover($0) }
        panel.intercept = { [weak self] in self?.press($0) ?? false }
        panel.contentView = host
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil, queue: .main) { [weak self] _ in self?.place() }
    }

    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    /// The open dashboard goes where it was dragged to; closed, it is always the notch.
    private func frame(open: Bool) -> NSRect? {
        guard let home = home(open: open) else { return nil }
        guard open else { return home }
        let offset = liveOffset ?? CGSize(width: model.settings.panelOffsetX, height: model.settings.panelOffsetY)
        return DashboardPlace.moved(home, by: offset, margin: Self.margin, screens: NSScreen.screens.map(\.frame))
    }

    /// Hanging from the notch.
    private func home(open: Bool) -> NSRect? {
        guard let screen else { return nil }
        let rect = ScreenGeometry.notchRect(frame: screen.frame, topInset: screen.safeAreaInsets.top,
                                            leftArea: screen.auxiliaryTopLeftArea, rightArea: screen.auxiliaryTopRightArea)
        hasNotch = rect != nil
        let size = rect?.size ?? CGSize(width: 180, height: 4)
        if size != notch { notch = size }
        let width: CGFloat, height: CGFloat
        if open {
            width = min(Self.openWidth, screen.frame.width - 80) + Self.margin * 2
            let header = rect?.height ?? 26
            let body = bodyHeight(wanted: storedHeight, available: screen.frame.height - header - 150)
            height = header + CGFloat(body) + Self.tabsHeight + Self.margin
        } else {
            // Grows a little to show how many screenshots are waiting.
            width = size.width + ((model.shelf.items.isEmpty && !model.assistant.listening) || rect == nil ? 0 : 68)
            height = size.height
        }
        let centre = rect?.midX ?? screen.frame.midX
        return NSRect(x: (centre - width / 2).rounded(), y: screen.frame.maxY - height, width: width, height: height)
    }

    func place() {
        guard let frame = frame(open: isOpen) else { return }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    func show() {
        place()
        if !hiddenForPrompter { panel.orderFrontRegardless() }
    }

    func hide() {
        close()
        panel.orderOut(nil)
    }

    func teleprompter(isVisible: Bool) {
        hiddenForPrompter = isVisible
        if isVisible {
            hide()
        } else if model.settings.enabled {
            show()
        }
    }

    /// A double tap anywhere on the notch opens it, and anywhere on the open panel closes it.
    /// Taps are timed here: macOS keeps counting up across quick pairs, so opening again
    /// straight after closing would arrive as the third and fourth click.
    private func press(_ event: NSEvent) -> Bool {
        let point = panel.convertPoint(toScreen: event.locationInWindow)
        // A double tap on a button or the resize bar belongs to that control.
        if model.expanded, isControl(event) {
            lastTap = nil
            return false
        }
        let double = lastTap.map {
            event.timestamp - $0.time <= NSEvent.doubleClickInterval && hypot(point.x - $0.point.x, point.y - $0.point.y) <= 16
        } ?? false
        lastTap = double ? nil : (event.timestamp, point)
        // While closed there is nothing else a tap could be for.
        guard double else { return !model.expanded }
        if model.expanded { close() } else { openFromNotch() }
        return true
    }

    private func isControl(_ event: NSEvent) -> Bool {
        guard let content = panel.contentView else { return false }
        let hit = content.hitTest(event.locationInWindow)
        return hit is HubResizeHandle.Handle || hit is HubMoveHandle.Handle || hit is NSControl
            || ControlMarker.covers(event.locationInWindow, in: content)
    }

    /// Straight to the files when the shelf is holding any.
    func openFromNotch() {
        open(model.assistant.listening ? .assistant : model.shelf.items.isEmpty ? .home : .shelf)
    }

    private func hover(_ inside: Bool) {
        guard inside, !model.expanded, model.settings.openOnHover else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, self.panel.frame.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation) else { return }
            self.open(.home)
        }
    }

    /// `hold` keeps it open until the pointer has visited, for opening from the menu bar.
    func open(_ tab: HubTab, hold: Bool = false) {
        guard model.settings.enabled, !hiddenForPrompter else { return }
        model.tab = tab
        let wasOpen = isOpen && model.expanded
        holdUntilEntered = hold
        outsideSince = nil
        guard !wasOpen, let frame = frame(open: true) else { return }
        isOpen = true
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [self] in
            model.expanded = true
            // After the panel is up, so reading the calendar cannot delay it.
            DispatchQueue.main.async { [self] in model.refresh() }
        }
        watch?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.watchPointer() }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private var storedHeight: Double {
        model.tab == .assistant ? model.settings.assistantHeight : model.settings.panelHeight
    }

    private func bodyHeight(wanted: Double, available: Double) -> Double {
        HubSettings.clampHeight(wanted, available: available,
                                minimum: model.tab == .assistant ? HubSettings.minimumAssistantHeight : 210)
    }

    private func store(height: Double) {
        if model.tab == .assistant {
            model.settings.assistantHeight = height
        } else {
            model.settings.panelHeight = height
        }
        place()
    }

    /// Drag of the bottom edge: the top stays on the screen edge and only the height changes.
    func resize(from start: CGFloat, by deltaY: CGFloat) {
        let header = hasNotch ? notch.height : 26
        let available = (screen?.frame.height ?? 900) - header - 150
        store(height: bodyHeight(wanted: Double(start - deltaY - header - Self.tabsHeight - Self.margin), available: available))
    }

    func resetHeight() {
        store(height: HubSettings.defaultPanelHeight)
    }

    // MARK: Dragging the open dashboard

    /// How far the panel is from its place under the notch, measured at its top left.
    private var offsetFromHome: CGSize? {
        home(open: true).map { CGSize(width: panel.frame.minX - $0.minX, height: panel.frame.maxY - $0.maxY) }
    }

    func beginMove() {
        guard isOpen, let offset = offsetFromHome else { return }
        moving = true
        moveStart = offset
        liveOffset = offset
    }

    func move(by delta: CGSize) {
        guard moving else { return }
        liveOffset = CGSize(width: moveStart.width + delta.width, height: moveStart.height + delta.height)
        place()
    }

    func endMove() {
        guard moving, let offset = offsetFromHome else { return }
        store(offset: DashboardPlace.snapped(offset))
    }

    /// Back under the notch.
    func resetPosition() {
        store(offset: .zero)
    }

    private func store(offset: CGSize) {
        moving = false
        liveOffset = nil
        var settings = model.settings
        settings.panelOffsetX = offset.width
        settings.panelOffsetY = offset.height
        model.settings = settings
        place()
    }

    private func watchPointer() {
        // The shell itself, without the shadow's margin.
        var shell = panel.frame.insetBy(dx: Self.margin, dy: 0)
        shell.origin.y += Self.margin
        shell.size.height -= Self.margin
        let inside = shell.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation)
        if inside { holdUntilEntered = false }
        // Stays up while you are reading answers.
        let reading = model.assistant.listening && model.tab == .assistant
        if inside || draggingOut || resizing || moving || reading || holdUntilEntered {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) > Self.lingerSeconds { close() }
        } else {
            outsideSince = Date()
        }
        if model.expanded, model.settings.showMusic, !model.testing { model.music.refresh() }
    }

    func close() {
        watch?.invalidate()
        watch = nil
        outsideSince = nil
        if model.message != "Working…" { model.dropped = [] }
        isOpen = false
        model.expanded = false
        place()
    }
}

/// The grip in the dashboard's top bar: drag it to put the open dashboard anywhere.
struct HubMoveHandle: NSViewRepresentable {
    let controller: HubPanelController

    final class Handle: NSView {
        weak var controller: HubPanelController?
        private var mouse = NSPoint.zero
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { controller?.resetPosition(); return }
            // The window moves under the pointer, so follow the pointer on the screen.
            mouse = NSEvent.mouseLocation
            controller?.beginMove()
        }
        override func mouseDragged(with event: NSEvent) {
            let now = NSEvent.mouseLocation
            controller?.move(by: CGSize(width: now.x - mouse.x, height: now.y - mouse.y))
        }
        override func mouseUp(with event: NSEvent) { controller?.endMove() }
    }

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.controller = controller
        view.toolTip = "Drag to move the dashboard. Double-click to put it back under the notch."
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.handle)
        view.setAccessibilityLabel("Move dashboard")
        return view
    }
    func updateNSView(_ view: Handle, context: Context) {}
}

/// The bar on the dashboard's bottom edge.
struct HubResizeHandle: NSViewRepresentable {
    let controller: HubPanelController

    final class Handle: NSView {
        weak var controller: HubPanelController?
        private var start: CGFloat = 0
        private var mouse = NSPoint.zero
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { controller?.resetHeight() }
            controller?.resizing = true
            start = window?.frame.height ?? 0
            mouse = screenPoint(event)
        }
        override func mouseDragged(with event: NSEvent) {
            controller?.resize(from: start, by: screenPoint(event).y - mouse.y)
        }
        override func mouseUp(with event: NSEvent) { controller?.resizing = false }
        /// The window grows downward during the drag, so compare positions on the screen.
        private func screenPoint(_ event: NSEvent) -> NSPoint {
            window?.convertPoint(toScreen: event.locationInWindow) ?? .zero
        }
        override func draw(_ dirtyRect: NSRect) {
            NSColor(white: 1, alpha: 0.35).setFill()
            NSBezierPath(roundedRect: NSRect(x: bounds.midX - 22, y: 5, width: 44, height: 4),
                         xRadius: 2, yRadius: 2).fill()
        }
    }

    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.controller = controller
        view.toolTip = "Drag to change the height. Double-click to reset."
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.handle)
        view.setAccessibilityLabel("Resize dashboard height")
        return view
    }
    func updateNSView(_ view: Handle, context: Context) {}
}

/// Collects the file URLs of a drop.
func loadFileURLs(_ providers: [NSItemProvider], then: @escaping ([URL]) -> Void) {
    let group = DispatchGroup()
    var urls: [Int: URL] = [:]
    for (index, provider) in providers.enumerated() {
        group.enter()
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            DispatchQueue.main.async {
                if let url, url.isFileURL { urls[index] = url }
                group.leave()
            }
        }
    }
    group.notify(queue: .main) { then(urls.sorted { $0.key < $1.key }.map(\.value)) }
}
