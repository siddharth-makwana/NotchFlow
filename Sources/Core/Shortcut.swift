import Foundation

public enum ShortcutAction: String, Codable, CaseIterable, Identifiable {
    case playPause, showHide, restart, faster, slower, backward, forward
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .playPause: return "Start or pause"
        case .showHide: return "Show or hide teleprompter"
        case .restart: return "Restart script"
        case .faster: return "Increase speed"
        case .slower: return "Decrease speed"
        case .backward: return "Move backward"
        case .forward: return "Move forward"
        }
    }
    /// Actions that only make sense while the prompter is on screen.
    public var requiresOverlay: Bool { self != .playPause && self != .showHide }
}

public struct Shortcut: Codable, Equatable, Hashable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public var label: String

    // Carbon modifier bits.
    public static let command: UInt32 = 1 << 8
    public static let shift: UInt32 = 1 << 9
    public static let option: UInt32 = 1 << 11
    public static let control: UInt32 = 1 << 12

    public init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.label = label
    }

    public var display: String {
        var s = ""
        if modifiers & Self.control != 0 { s += "⌃" }
        if modifiers & Self.option != 0 { s += "⌥" }
        if modifiers & Self.shift != 0 { s += "⇧" }
        if modifiers & Self.command != 0 { s += "⌘" }
        return s + label
    }

    /// A global shortcut needs Command, Control or Option; Shift alone would swallow typing.
    public var isValidGlobal: Bool { modifiers & (Self.command | Self.control | Self.option) != 0 }

    public func sameKeys(as other: Shortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }

    public static let defaults: [String: Shortcut] = {
        let cs = command | shift
        return [
            ShortcutAction.playPause.rawValue: Shortcut(keyCode: 35, modifiers: cs, label: "P"),
            ShortcutAction.showHide.rawValue: Shortcut(keyCode: 4, modifiers: cs, label: "H"),
            ShortcutAction.restart.rawValue: Shortcut(keyCode: 15, modifiers: cs, label: "R"),
            ShortcutAction.faster.rawValue: Shortcut(keyCode: 126, modifiers: cs, label: "↑"),
            ShortcutAction.slower.rawValue: Shortcut(keyCode: 125, modifiers: cs, label: "↓"),
            ShortcutAction.backward.rawValue: Shortcut(keyCode: 123, modifiers: cs, label: "←"),
            ShortcutAction.forward.rawValue: Shortcut(keyCode: 124, modifiers: cs, label: "→"),
        ]
    }()

    public static func conflict(_ candidate: Shortcut, for action: ShortcutAction,
                                in map: [String: Shortcut]) -> ShortcutAction? {
        ShortcutAction.allCases.first {
            $0 != action && map[$0.rawValue]?.sameKeys(as: candidate) == true
        }
    }
}
