import AppKit
import ScreenCaptureKit

/// Takes a real screenshot with ScreenCaptureKit so the user can see what a capture contains.
enum CaptureTest {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    struct Result {
        let image: NSImage
        let displayName: String
    }

    @MainActor
    static func run(overlayFrame: NSRect, screen: NSScreen) async throws -> Result {
        guard hasPermission else {
            CGRequestScreenCaptureAccess()
            throw DocumentIO.Failure("Allow NotchFlow under System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen it.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard let display = content.displays.first(where: { $0.displayID == number }) else {
            throw DocumentIO.Failure("The display could not be captured.")
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCStreamConfiguration()
        // Only the overlay's area (plus a little context) is captured.
        let area = overlayFrame.insetBy(dx: -40, dy: -40).intersection(screen.frame)
        configuration.sourceRect = CGRect(x: area.minX - screen.frame.minX, y: screen.frame.maxY - area.maxY,
                                          width: area.width, height: area.height)
        configuration.width = Int(area.width * screen.backingScaleFactor)
        configuration.height = Int(area.height * screen.backingScaleFactor)
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return Result(image: NSImage(cgImage: image, size: area.size), displayName: screen.localizedName)
    }
}
