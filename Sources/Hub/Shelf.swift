import AppKit
import SwiftUI

/// Notices new screenshot files, and optionally screenshots sent to the clipboard.
final class ScreenshotWatcher {
    var onFile: (URL) -> Void = { _ in }
    var onClipboard: (Data) -> Void = { _ in }
    var onProblem: (String) -> Void = { _ in }

    private var source: DispatchSourceFileSystemObject?
    private var clipboardTimer: Timer?
    private var changeCount = 0
    private var seen: Set<String> = []
    private var started = Date()
    private var generation = 0
    private let queue = DispatchQueue(label: "app.notchflow.screenshots")

    static var screenshotFolder: URL {
        if let location = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String {
            return URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    static func isScreenshot(_ url: URL) -> Bool {
        guard ["png", "jpg", "jpeg", "heic", "tiff", "pdf"].contains(url.pathExtension.lowercased()),
              !url.lastPathComponent.hasPrefix(".") else { return false }
        if getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0 { return true }
        let name = url.lastPathComponent
        return name.hasPrefix("Screenshot ") || name.hasPrefix("Screen Shot ")
    }

    func start(folder: URL, clipboard: Bool) {
        started = Date().addingTimeInterval(-2)
        generation += 1
        let current = generation
        // Listing the folder may raise a permission prompt, so stay off the main thread.
        queue.async { [weak self] in
            guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil else {
                DispatchQueue.main.async {
                    self?.onProblem("NotchFlow may not read the screenshot folder. Allow it under System Settings → Privacy & Security → Files and Folders.")
                }
                return
            }
            DispatchQueue.main.async { self?.observe(folder, generation: current) }
        }
        if clipboard {
            changeCount = NSPasteboard.general.changeCount
            clipboardTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkClipboard() }
        }
    }

    private func observe(_ folder: URL, generation current: Int) {
        guard current == generation else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return onProblem("The screenshot folder could not be opened.") }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            // The attribute that marks a screenshot can arrive just after the file.
            for delay in [0.25, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.scan(folder, generation: current) }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    private func scan(_ folder: URL, generation current: Int) {
        guard current == generation,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey],
                                                                       options: [.skipsHiddenFiles]) else { return }
        let fresh = files.compactMap { url -> (URL, Date)? in
            guard !seen.contains(url.path),
                  let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
                  created >= started, Self.isScreenshot(url) else { return nil }
            return (url, created)
        }
        for (url, _) in fresh.sorted(by: { $0.1 < $1.1 }) {
            seen.insert(url.path)
            onFile(url)
        }
    }

    private func checkClipboard() {
        let board = NSPasteboard.general
        guard board.changeCount != changeCount else { return }
        changeCount = board.changeCount
        let types = board.types ?? []
        // A bare picture, with no file or text alongside, is what a clipboard screenshot looks like.
        guard !types.contains(.fileURL), !types.contains(.string),
              types.contains(.png) || types.contains(.tiff) else { return }
        if let data = board.data(forType: .png) {
            onClipboard(data)
        } else if let tiff = board.data(forType: .tiff),
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            onClipboard(png)
        }
    }

    func stop() {
        generation += 1
        source?.cancel()
        source = nil
        clipboardTimer?.invalidate()
        clipboardTimer = nil
    }
}

/// A shelf thumbnail that can be clicked to copy or dragged into another app.
struct DraggableThumbnail: NSViewRepresentable {
    let path: String
    let model: HubModel
    let controller: HubPanelController

    final class Thumb: NSView, NSDraggingSource {
        var path = ""
        weak var model: HubModel?
        weak var controller: HubPanelController?
        var image: NSImage?
        private var down = NSPoint.zero
        private var dragged = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let image, image.size.width > 0, image.size.height > 0 else { return }
            let area = bounds.insetBy(dx: 4, dy: 4)
            let scale = min(area.width / image.size.width, area.height / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                                  width: size.width, height: size.height))
        }

        override func mouseDown(with event: NSEvent) {
            down = event.locationInWindow
            dragged = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard !dragged, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 4,
                  let model else { return }
            dragged = true
            let items = model.group(for: path).enumerated().map { index, url -> NSDraggingItem in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                item.setDraggingFrame(bounds.offsetBy(dx: CGFloat(index) * 6, dy: CGFloat(index) * -6),
                                      contents: index == 0 ? image : NSWorkspace.shared.icon(forFile: url.path))
                return item
            }
            controller?.draggingOut = true
            beginDraggingSession(with: items, event: event, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            guard !dragged, let model else { return }
            if event.modifierFlags.contains(.command) {
                model.toggleSelection(path)
            } else {
                model.copy(model.group(for: path))
            }
        }

        /// Copy only: dragging to Finder must never move the original away.
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            controller?.draggingOut = false
        }
    }

    static func thumbnail(_ path: String) -> NSImage {
        let url = URL(fileURLWithPath: path)
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 300] as CFDictionary
        if FileKind.of(url) == .image, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
        return NSWorkspace.shared.icon(forFile: path)
    }

    func makeNSView(context: Context) -> Thumb {
        let view = Thumb()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        return view
    }

    func updateNSView(_ view: Thumb, context: Context) {
        view.model = model
        view.controller = controller
        if view.path != path {
            view.path = path
            view.image = Self.thumbnail(path)
            view.setAccessibilityLabel("Copy \((path as NSString).lastPathComponent)")
            view.needsDisplay = true
        }
    }
}
