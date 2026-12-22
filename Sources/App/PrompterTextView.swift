import AppKit

extension NSColor {
    convenience init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                  blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? .black
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

enum PrompterFont {
    static var dyslexicInstalled: Bool {
        NSFontManager.shared.availableFontFamilies.contains { $0.localizedCaseInsensitiveContains("OpenDyslexic") }
    }

    static func font(for look: Look) -> NSFont {
        let size = CGFloat(look.fontSize)
        let weight: NSFont.Weight
        switch look.fontWeight {
        case .light: weight = .light
        case .regular: weight = .regular
        case .medium: weight = .medium
        case .semibold: weight = .semibold
        case .bold: weight = .bold
        }
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        func designed(_ design: NSFontDescriptor.SystemDesign) -> NSFont {
            base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        }
        func family(_ name: String) -> NSFont {
            let strength: Int
            switch look.fontWeight {
            case .light: strength = 3
            case .regular: strength = 5
            case .medium: strength = 6
            case .semibold: strength = 8
            case .bold: strength = 9
            }
            return NSFontManager.shared.font(withFamily: name, traits: [], weight: strength, size: size) ?? base
        }
        switch look.fontStyle {
        case .system: return base
        case .serif: return designed(.serif)
        case .rounded: return designed(.rounded)
        case .mono: return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        case .dyslexic:
            let name = NSFontManager.shared.availableFontFamilies.first { $0.localizedCaseInsensitiveContains("OpenDyslexic") }
            return name.map(family) ?? base
        case .custom: return family(look.customFont)
        }
    }

    static func lineHeight(for look: Look) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: font(for: look)) + CGFloat(look.lineSpacing)
    }
}

/// Draws a script and scrolls it smoothly, with per-line fading and word highlighting.
final class PrompterTextView: NSView {
    private struct Row { let glyphs: NSRange; let rect: NSRect }

    private let storage = NSTextStorage()
    private let manager = NSLayoutManager()
    private let container = NSTextContainer()
    private var rows: [Row] = []
    private var map = LineMap(lines: [], wordCount: 0)
    private var document = ScriptDocument.parse("")
    private var look = Look()
    private var mirrored = false
    private var version = -1
    private var laidOutWidth: CGFloat = 0
    private var shownOffset: CGFloat = 0
    /// Top of the line being read, in text coordinates.
    private var shownFocus: CGFloat = 0
    private var progress: Double = 0
    private var highlighted: NSRange?
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0

    /// Set for the live overlay; nil for the static preview in settings.
    weak var prompter: Prompter?

    override init(frame: NSRect) {
        super.init(frame: frame)
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        wantsLayer = true
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("Teleprompter script")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func accessibilityValue() -> Any? { prompter?.currentLineText }

    func configure(document: ScriptDocument, version: Int, look: Look, mirrored: Bool, progress: Double) {
        let relayout = version != self.version || look != self.look
        self.document = document
        self.version = version
        self.look = look
        self.mirrored = mirrored
        self.progress = progress
        if relayout { laidOutWidth = 0 }
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let width = max(40, bounds.width - 2 * CGFloat(look.margin))
        if width != laidOutWidth { relayoutText(width: width) }
        refresh()
    }

    private func relayoutText(width: CGFloat) {
        laidOutWidth = width
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = CGFloat(look.lineSpacing)
        paragraph.alignment = look.alignment == .left ? .natural : look.alignment == .center ? .center : .right
        let font = PrompterFont.font(for: look)
        let color = NSColor(hex: look.textColor)
        let text = NSMutableAttributedString(string: document.text,
                                             attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
        for marker in document.markers {
            text.addAttributes([.foregroundColor: color.withAlphaComponent(0.4), .obliqueness: 0.16], range: marker.range)
        }
        // Blank lines are drawn short: a paragraph break should not cost a whole line of the notch.
        let string = document.text as NSString
        for i in 0..<string.length where string.character(at: i) == 10 && (i == 0 || string.character(at: i - 1) == 10) {
            text.addAttribute(.font, value: NSFont.systemFont(ofSize: max(3, font.pointSize * 0.35)),
                              range: NSRange(location: i, length: 1))
        }
        storage.setAttributedString(text)
        highlighted = nil
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)

        rows = []
        var lines: [LineMap.Line] = []
        var word = 0
        let all = NSRange(location: 0, length: manager.numberOfGlyphs)
        manager.enumerateLineFragments(forGlyphRange: all) { rect, _, _, glyphs, _ in
            self.rows.append(Row(glyphs: glyphs, rect: rect))
            let characters = self.manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            while word < self.document.words.count, self.document.words[word].range.location < characters.location { word += 1 }
            if word < self.document.words.count, self.document.words[word].range.location < NSMaxRange(characters) {
                lines.append(.init(firstWord: word, top: Double(rect.minY), height: Double(rect.height)))
            }
        }
        map = LineMap(lines: lines, wordCount: document.wordCount)
        prompter?.lineMap = map
        (shownOffset, shownFocus) = scrollTarget()
    }

    private func scrollTarget() -> (CGFloat, CGFloat) {
        let target = map.scrollTarget(forProgress: progress, lineHeight: Double(PrompterFont.lineHeight(for: look)),
                                      linesAbove: min(look.guideLine, max(0, look.visibleLines - 1)))
        return (CGFloat(target.offset), CGFloat(target.focus))
    }

    private var isOffTarget: Bool {
        let (offset, focus) = scrollTarget()
        return abs(offset - shownOffset) > 0.02 || abs(focus - shownFocus) > 0.02
    }

    /// Updates the highlight and repaints. Returns false once scrolling has settled.
    @discardableResult
    private func refresh(dt: Double = 0) -> Bool {
        if let prompter { progress = prompter.engine.progress }
        let (offset, focus) = scrollTarget()
        var moving = false
        if dt > 0, abs(offset - shownOffset) + abs(focus - shownFocus) > 0.3,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let step = CGFloat(min(1, dt * 12))
            shownOffset += (offset - shownOffset) * step
            shownFocus += (focus - shownFocus) * step
            moving = true
        } else {
            (shownOffset, shownFocus) = (offset, focus)
        }

        var range: NSRange?
        let index = Int(progress)
        if look.highlightWord, index < document.words.count { range = document.words[index].range }
        if range != highlighted {
            let length = storage.length
            if let old = highlighted, NSMaxRange(old) <= length {
                manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: old)
            }
            if let range, NSMaxRange(range) <= length {
                manager.addTemporaryAttribute(.foregroundColor, value: NSColor(hex: look.highlightColor), forCharacterRange: range)
            }
            highlighted = range
        }
        needsDisplay = true
        return moving
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, !rows.isEmpty else { return }
        let height = PrompterFont.lineHeight(for: look)
        let originY = 4 - shownOffset
        let readingY = originY + shownFocus
        let originX = CGFloat(look.margin)

        context.saveGState()
        if mirrored {
            context.translateBy(x: bounds.width, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        if look.highlightLine {
            context.setFillColor(NSColor(hex: look.highlightColor).withAlphaComponent(0.14).cgColor)
            context.fill(CGRect(x: originX - 6, y: readingY - 1, width: bounds.width - 2 * originX + 12, height: height))
        }

        // Rows are in vertical order: skip straight to the first visible one.
        var low = 0, high = rows.count
        while low < high {
            let mid = (low + high) / 2
            if rows[mid].rect.maxY + originY < 0 { low = mid + 1 } else { high = mid }
        }
        var i = low
        while i < rows.count, rows[i].rect.minY + originY < bounds.height {
            let row = rows[i]
            var alpha: CGFloat = 1
            if look.fadeLines {
                let distance = (row.rect.minY - shownFocus) / height
                if distance < 0 {
                    alpha = max(0.3, 1 + distance * 0.62)
                } else {
                    alpha = distance <= 1 ? 1 - 0.45 * distance : max(0.3, 0.55 - (distance - 1) * 0.12)
                }
            }
            // A line that would be cut off at the bottom fades in as it scrolls into view.
            let visible = (bounds.height - (row.rect.minY + originY)) / height
            alpha *= visible >= 0.9 ? 1 : max(0, visible - 0.35)
            // The line just read dissolves upward, under the camera, instead of being sliced.
            let above = 4 - (row.rect.minY + originY)
            if above > 0 { alpha *= max(0, 1 - above / (height * 0.75)) }
            context.saveGState()
            context.setAlpha(alpha)
            manager.drawGlyphs(forGlyphRange: row.glyphs, at: NSPoint(x: originX, y: originY))
            context.restoreGState()
            i += 1
        }
        context.restoreGState()

        if look.readingGuide {
            NSColor(hex: look.highlightColor).setFill()
            let y = readingY + (height - CGFloat(look.lineSpacing)) / 2
            for (x, direction) in [(CGFloat(5), CGFloat(1)), (bounds.width - 5, -1)] {
                let arrow = NSBezierPath()
                arrow.move(to: NSPoint(x: x, y: y - 5))
                arrow.line(to: NSPoint(x: x + 8 * direction, y: y))
                arrow.line(to: NSPoint(x: x, y: y + 5))
                arrow.fill()
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let prompter else { return super.scrollWheel(with: event) }
        var delta = event.scrollingDeltaY
        if !event.hasPreciseScrollingDeltas { delta *= PrompterFont.lineHeight(for: look) / 2 }
        if delta != 0 { prompter.scrub(points: Double(-delta)) }
    }

    // MARK: Frame clock

    /// Runs only while something is moving, to keep idle CPU use at zero.
    func startClock() {
        guard link == nil, window != nil else { return }
        lastTick = 0
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stopClock() {
        link?.invalidate()
        link = nil
    }

    var isClockRunning: Bool { link != nil }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTick == 0 ? 1.0 / 60 : min(0.1, now - lastTick)
        lastTick = now
        let word = highlighted
        prompter?.tick(dt)
        if let prompter { progress = prompter.engine.progress }
        // Skip redrawing when nothing visibly changed (pauses, silence, countdown).
        let index = Int(progress)
        let nextWord = look.highlightWord && index < document.words.count ? document.words[index].range : nil
        var moving = false
        if isOffTarget || nextWord != word { moving = refresh(dt: dt) }
        if prompter?.isPlaying != true && !moving {
            refresh()
            stopClock()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopClock() }
    }
}
