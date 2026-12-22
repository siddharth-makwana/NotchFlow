import Carbon.HIToolbox

/// System-wide hot keys through Carbon, which needs no Accessibility permission.
final class HotKeyCenter {
    var handler: (ShortcutAction) -> Void = { _ in }
    private var references: [EventHotKeyRef] = []
    private(set) var registered: [ShortcutAction] = []
    private var eventHandler: EventHandlerRef?
    private static let signature: OSType = 0x4E544346 // "NTCF"

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let actions = ShortcutAction.allCases
            guard status == noErr, id.signature == HotKeyCenter.signature, Int(id.id) < actions.count else {
                return OSStatus(eventNotHandledErr)
            }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { center.handler(actions[Int(id.id)]) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }

    /// Returns the actions that the system refused to register.
    func register(_ map: [String: Shortcut], actions: [ShortcutAction]) -> Set<ShortcutAction> {
        unregisterAll()
        var failed: Set<ShortcutAction> = []
        for action in actions {
            guard let shortcut = map[action.rawValue], let index = ShortcutAction.allCases.firstIndex(of: action) else { continue }
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers,
                                             EventHotKeyID(signature: Self.signature, id: UInt32(index)),
                                             GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference {
                references.append(reference)
                registered.append(action)
            } else {
                failed.insert(action)
            }
        }
        return failed
    }

    func unregisterAll() {
        references.forEach { UnregisterEventHotKey($0) }
        references = []
        registered = []
    }

    /// Shortcuts that macOS itself currently uses (Spotlight, screenshots, Mission Control…).
    static func systemUses(_ shortcut: Shortcut) -> Bool {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr,
              let list = unmanaged?.takeRetainedValue() as? [[String: Any]] else { return false }
        return list.contains {
            ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true
                && ($0[kHISymbolicHotKeyCode as String] as? Int) == Int(shortcut.keyCode)
                && ($0[kHISymbolicHotKeyModifiers as String] as? Int) == Int(shortcut.modifiers)
        }
    }
}
