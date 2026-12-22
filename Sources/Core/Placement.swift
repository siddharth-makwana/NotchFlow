import Foundation
import CoreGraphics

public enum Placement: String, Codable, CaseIterable, Identifiable {
    case notch, topCenter, topLeft, topRight, bottomCenter, bottomLeft, bottomRight, floating
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .notch: return "Camera Notch"
        case .topCenter: return "Top Centre"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomCenter: return "Bottom Centre"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .floating: return "Floating Window"
        }
    }
}

/// Geometry of one screen, in AppKit global coordinates.
public struct ScreenGeometry: Equatable {
    public var frame: CGRect
    public var visibleFrame: CGRect
    /// Physical camera housing, if the screen has one.
    public var notch: CGRect?

    public init(frame: CGRect, visibleFrame: CGRect, notch: CGRect?) {
        self.frame = frame; self.visibleFrame = visibleFrame; self.notch = notch
    }

    /// Derives the notch from the two unobscured areas on either side of it.
    public static func notchRect(frame: CGRect, topInset: CGFloat, leftArea: CGRect?, rightArea: CGRect?) -> CGRect? {
        guard topInset > 0, let left = leftArea, let right = rightArea else { return nil }
        let width = frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return CGRect(x: frame.minX + left.width, y: frame.maxY - topInset, width: width, height: topInset)
    }
}

public enum OverlayLayout {
    public static let minSize = CGSize(width: 240, height: 70)

    public static func clampedSize(_ size: CGSize, in screen: ScreenGeometry) -> CGSize {
        CGSize(width: min(max(size.width, minSize.width), screen.frame.width),
               height: min(max(size.height, minSize.height), screen.frame.height * 0.8))
    }

    /// `size` is the size of the text area; in notch mode the notch height is added above it.
    /// `offset.x` moves right, `offset.y` moves down. Notch mode ignores the offset.
    public static func frame(placement: Placement, size: CGSize, offset: CGPoint,
                             floatingOrigin: CGPoint?, screen: ScreenGeometry) -> CGRect {
        var size = clampedSize(size, in: screen)
        let margin: CGFloat = 12

        if placement == .notch {
            let inset = screen.notch?.height ?? 0
            if let notch = screen.notch { size.width = max(size.width, notch.width + 40) }
            size.height += inset
            let centre = screen.notch?.midX ?? screen.frame.midX
            let x = min(max(centre - size.width / 2, screen.frame.minX), screen.frame.maxX - size.width)
            return CGRect(x: x.rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        }

        let area = screen.visibleFrame
        var origin = CGPoint.zero
        switch placement {
        case .topLeft, .bottomLeft: origin.x = area.minX + margin
        case .topRight, .bottomRight: origin.x = area.maxX - margin - size.width
        default: origin.x = area.midX - size.width / 2
        }
        switch placement {
        case .topLeft, .topCenter, .topRight: origin.y = area.maxY - margin - size.height
        case .floating: origin.y = area.midY - size.height / 2
        default: origin.y = area.minY + margin
        }
        if placement == .floating, let saved = floatingOrigin {
            origin = saved
        } else {
            origin.x += offset.x
            origin.y -= offset.y
        }
        // Keep the whole overlay on the screen, e.g. after a resolution change.
        origin.x = min(max(origin.x, screen.frame.minX), screen.frame.maxX - size.width)
        origin.y = min(max(origin.y, screen.frame.minY), screen.frame.maxY - size.height)
        return CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size)
    }
}
