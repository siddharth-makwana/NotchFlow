import AppKit

struct DisplayInfo: Identifiable, Equatable {
    let id: String
    let name: String
    let geometry: ScreenGeometry
    var hasNotch: Bool { geometry.notch != nil }
}

final class DisplayManager {
    private(set) var displays: [DisplayInfo] = []
    var onChange: () -> Void = {}
    private var observer: NSObjectProtocol?

    init() {
        reload(notify: false)
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil, queue: .main) { [weak self] _ in self?.reload() }
    }

    static func identifier(_ screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        if let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return String(number)
    }

    func reload(notify: Bool = true) {
        displays = NSScreen.screens.map { screen in
            let notch = ScreenGeometry.notchRect(frame: screen.frame, topInset: screen.safeAreaInsets.top,
                                                 leftArea: screen.auxiliaryTopLeftArea,
                                                 rightArea: screen.auxiliaryTopRightArea)
            return DisplayInfo(id: Self.identifier(screen), name: screen.localizedName,
                               geometry: ScreenGeometry(frame: screen.frame, visibleFrame: screen.visibleFrame, notch: notch))
        }
        if notify { onChange() }
    }

    /// The chosen display, or the notched one, or the main one if the choice is disconnected.
    func target(_ preferred: String) -> DisplayInfo? {
        displays.first { $0.id == preferred } ?? displays.first { $0.hasNotch } ?? displays.first
    }
}
