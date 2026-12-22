import AppKit
import SwiftUI

/// The dashboard's shared look: a solid black shell that reads as part of the notch, system fonts
/// and colours, continuous corners and an 8 pt rhythm.
enum Style {
    static let gap: CGFloat = 8
    static let shellRadius: CGFloat = 36
    static let cardRadius: CGFloat = 18
    static let tileRadius: CGFloat = 12
    static var card: RoundedRectangle { RoundedRectangle(cornerRadius: cardRadius, style: .continuous) }
    static var tile: RoundedRectangle { RoundedRectangle(cornerRadius: tileRadius, style: .continuous) }
}

extension View {
    /// A grouped content area.
    func cardSurface() -> some View {
        padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.white.opacity(0.11), in: Style.card)
    }
}

/// Highlights under the pointer and dims while pressed, as system controls do.
struct HoverStyle<S: InsettableShape>: ButtonStyle {
    let shape: S
    var rest = 0.0
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        Highlight(configuration: configuration, style: self).ownsDoubleTap()
    }

    private struct Highlight: View {
        let configuration: Configuration
        let style: HoverStyle
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .background(.white.opacity(style.selected ? 1 : hovering ? style.rest + 0.1 : style.rest), in: style.shape)
                .contentShape(style.shape)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

struct CardTitle: View {
    let text: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
            Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
    }
}

struct Card<Content: View>: View {
    let title: String
    let icon: String
    let tint: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Style.gap) {
            CardTitle(text: title, icon: icon, tint: tint)
            content
            Spacer(minLength: 0)
        }
        .cardSurface()
    }
}

/// Quiet explanatory text, used for empty states.
struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Marks where a control is, so a double tap there is left to it instead of closing the panel.
/// SwiftUI buttons have no view of their own to ask about.
struct ControlMarker: NSViewRepresentable {
    final class View: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ view: View, context: Context) {}

    static func covers(_ location: NSPoint, in root: NSView) -> Bool {
        root.subviews.contains {
            !$0.isHidden && (($0 is View && $0.bounds.contains($0.convert(location, from: nil))) || covers(location, in: $0))
        }
    }
}

extension SwiftUI.View {
    func ownsDoubleTap() -> some SwiftUI.View { background(ControlMarker()) }
}
