import AppKit
import SwiftUI

/// Frosted glass that blurs whatever is behind the window, cut to the notch shape.
private struct Frost: NSViewRepresentable {
    let shoulder: CGFloat
    let radius: CGFloat

    final class View: NSVisualEffectView {
        var shoulder: CGFloat = 0
        var radius: CGFloat = 0
        private var masked = CGSize.zero
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            guard bounds.size != masked, bounds.width > 0 else { return }
            masked = bounds.size
            // Behind-window blur ignores SwiftUI clipping, so it needs its own mask.
            let shape = NotchShape(shoulder: shoulder, radius: radius)
            maskImage = NSImage(size: bounds.size, flipped: true) { rect in
                NSColor.black.setFill()
                NSBezierPath(cgPath: shape.path(in: rect).cgPath).fill()
                return true
            }
        }
    }

    func makeNSView(context: Context) -> View {
        let view = View()
        view.shoulder = shoulder
        view.radius = radius
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .vibrantDark)
        return view
    }
    func updateNSView(_ view: View, context: Context) {}
}

/// Black where it meets the camera, thinning into glass towards the bottom.
struct GlassShell: View {
    static let shoulder: CGFloat = 14
    static let radius: CGFloat = 34
    let header: CGFloat
    let height: CGFloat

    var body: some View {
        let shape = NotchShape(shoulder: Self.shoulder, radius: Self.radius)
        let solid = min(1, header / max(height, 1))
        ZStack {
            Frost(shoulder: Self.shoulder, radius: Self.radius)
            shape.fill(LinearGradient(stops: [.init(color: .black, location: 0),
                                              .init(color: .black, location: solid),
                                              .init(color: .black.opacity(0.55), location: min(1, solid + 0.3)),
                                              .init(color: .black.opacity(0.35), location: 1)],
                                      startPoint: .top, endPoint: .bottom))
        }
    }
}
