import AppKit
import MacPulseCore

/// Sets fonts, hides markers and records what the layout manager has to draw.
@MainActor
enum MarkdownStyler {
    private static let body = NSFont.systemFont(ofSize: 14)
    private static let mono = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    private static let ink = NSColor.white.withAlphaComponent(0.86)
    private static let faint = NSColor.white.withAlphaComponent(0.35)

    static func apply(to textView: MarkdownTextView) {
        guard let storage = textView.textStorage,
              let layout = textView.layoutManager as? MarkdownLayoutManager
        else { return }
        let text = textView.string
        let lines = MarkdownOutline.lines(of: text)
        textView.lines = lines

        var hidden = IndexSet()
        var decorations: [MarkdownLayoutManager.Decoration] = []
        let base: [NSAttributedString.Key: Any] = [
            .font: body, .foregroundColor: ink, .paragraphStyle: paragraph(),
        ]

        storage.beginEditing()
        storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
        for line in lines {
            // Includes the newline, which gives an empty line its height.
            let whole = NSRange(
                location: line.range.location,
                length: min(line.range.length + 1, storage.length - line.range.location)
            )
            var isCode = false
            switch line.kind {
            case .heading(let level):
                let size: CGFloat = [26, 21, 17, 15, 14, 13][level - 1]
                storage.addAttributes([
                    .font: NSFont.systemFont(ofSize: size, weight: .bold),
                    .paragraphStyle: paragraph(before: level < 3 ? 12 : 8),
                ], range: whole)
                if textView.hidesMarker(of: line) {
                    hidden.insert(integersIn: line.marker.location..<line.contentStart)
                } else {
                    storage.addAttribute(.foregroundColor, value: faint, range: line.marker)
                }
            case .bullet, .todo:
                let prefix = NSRange(location: line.range.location, length: line.contentStart - line.range.location)
                let width = (storage.string as NSString).substring(with: prefix).size(withAttributes: [.font: body]).width
                // A little air between the bullet or box and the text.
                storage.addAttribute(.paragraphStyle, value: paragraph(hanging: width + 4), range: whole)
                storage.addAttribute(.kern, value: 4, range: NSRange(location: line.contentStart - 1, length: 1))
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: line.marker)
                if case .todo(let done) = line.kind {
                    decorations.append(.init(kind: .checkbox(done), range: line.marker))
                    if done {
                        storage.addAttributes([
                            .foregroundColor: faint, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        ], range: NSRange(location: line.contentStart, length: NSMaxRange(line.range) - line.contentStart))
                    }
                } else {
                    decorations.append(.init(kind: .bullet, range: line.marker))
                }
            case .numbered:
                storage.addAttribute(.foregroundColor, value: faint, range: line.marker)
            case .quote:
                storage.addAttributes([
                    .foregroundColor: NSColor.white.withAlphaComponent(0.62),
                    .paragraphStyle: paragraph(indent: 16),
                ], range: whole)
                if textView.hidesMarker(of: line) {
                    hidden.insert(integersIn: line.marker.location..<line.contentStart)
                }
                // Hidden glyphs belong to the line above, so the bar follows the text only.
                let start = textView.hidesMarker(of: line) ? line.contentStart : line.range.location
                decorations.append(.init(kind: .quote, range: NSRange(location: start, length: NSMaxRange(whole) - start)))
            case .divider:
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: line.range)
                decorations.append(.init(kind: .divider, range: whole))
            case .fence, .code, .table:
                isCode = true
                storage.addAttributes([
                    .font: mono,
                    .foregroundColor: line.kind == .fence ? faint : ink,
                    .paragraphStyle: paragraph(spacing: 0, indent: 10),
                ], range: whole)
                if line.kind != .table { decorations.append(.init(kind: .code, range: whole)) }
            case .paragraph:
                break
            }
            if !isCode {
                inline(MarkdownOutline.spans(of: text, in: NSRange(
                    location: line.contentStart, length: NSMaxRange(line.range) - line.contentStart
                )), in: storage, hidden: &hidden)
            }
        }
        layout.hidden = hidden
        layout.decorations = decorations
        storage.endEditing()

        let everything = NSRange(location: 0, length: storage.length)
        layout.invalidateGlyphs(forCharacterRange: everything, changeInLength: 0, actualCharacterRange: nil)
        layout.invalidateLayout(forCharacterRange: everything, actualCharacterRange: nil)
        textView.typingAttributes = base
        textView.needsDisplay = true
    }

    private static func inline(_ spans: [MarkdownSpan], in storage: NSTextStorage, hidden: inout IndexSet) {
        for span in spans {
            switch span.kind {
            case .bold: convert(.boldFontMask, in: storage, range: span.content)
            case .italic: convert(.italicFontMask, in: storage, range: span.content)
            case .code:
                storage.addAttributes([
                    .font: mono,
                    .foregroundColor: NSColor(srgbRed: 0.93, green: 0.55, blue: 0.5, alpha: 1),
                    .backgroundColor: NSColor.white.withAlphaComponent(0.08),
                ], range: span.content)
            case .strike:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.content)
            case .link:
                storage.addAttributes([
                    .foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue,
                ], range: span.content)
            }
            for marker in span.markers {
                hidden.insert(integersIn: marker.location..<NSMaxRange(marker))
            }
        }
    }

    private static func convert(_ trait: NSFontTraitMask, in storage: NSTextStorage, range: NSRange) {
        storage.enumerateAttribute(.font, in: range) { value, part, _ in
            guard let font = value as? NSFont else { return }
            storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: part)
        }
    }

    private static func paragraph(
        before: CGFloat = 0, spacing: CGFloat = 5, indent: CGFloat = 0, hanging: CGFloat = 0
    ) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = before
        style.paragraphSpacing = spacing
        style.lineSpacing = 3
        style.firstLineHeadIndent = indent
        style.headIndent = indent + hanging
        return style
    }
}

/// Leaves hidden markers without glyphs and draws the parts that are not text.
final class MarkdownLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    struct Decoration {
        enum Kind { case bullet, checkbox(Bool), quote, divider, code }
        let kind: Kind
        let range: NSRange
    }

    var hidden = IndexSet()
    var decorations: [Decoration] = []

    override init() {
        super.init()
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: NSFont,
        forGlyphRange range: NSRange
    ) -> Int {
        var changed = Array(UnsafeBufferPointer(start: properties, count: range.length))
        for index in 0..<range.length where hidden.contains(characterIndexes[index]) {
            changed[index] = .null
        }
        setGlyphs(glyphs, properties: &changed, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
        return range.length
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let length = textStorage?.length ?? 0
        for decoration in decorations
        where NSMaxRange(decoration.range) <= length && NSIntersectionRange(decoration.range, shown).length > 0 {
            draw(decoration, at: origin)
        }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }

    private func draw(_ decoration: Decoration, at origin: NSPoint) {
        guard let container = textContainers.first else { return }
        let glyphs = glyphRange(forCharacterRange: decoration.range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return }
        let box = boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
        let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            .offsetBy(dx: origin.x, dy: origin.y)

        switch decoration.kind {
        case .bullet:
            NSColor.white.withAlphaComponent(0.7).setFill()
            NSBezierPath(ovalIn: NSRect(x: box.minX + 2, y: box.midY - 2.5, width: 5, height: 5)).fill()
        case .checkbox(let done):
            let square = NSRect(x: box.minX + 1, y: box.midY - 7, width: 14, height: 14)
            let path = NSBezierPath(roundedRect: square, xRadius: 3, yRadius: 3)
            if done {
                NSColor.controlAccentColor.setFill()
                path.fill()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: square.minX + 3, y: square.midY))
                tick.line(to: NSPoint(x: square.minX + 6, y: square.midY + 3))
                tick.line(to: NSPoint(x: square.maxX - 3, y: square.midY - 3))
                tick.lineWidth = 1.6
                NSColor.white.setStroke()
                tick.stroke()
            } else {
                NSColor.white.withAlphaComponent(0.45).setStroke()
                path.stroke()
            }
        case .quote:
            NSColor.white.withAlphaComponent(0.3).setFill()
            NSRect(x: line.minX + 4, y: box.minY, width: 3, height: box.height).fill()
        case .divider:
            NSColor.white.withAlphaComponent(0.16).setFill()
            NSRect(x: line.minX + 4, y: box.midY, width: line.width - 8, height: 1).fill()
        case .code:
            NSColor.white.withAlphaComponent(0.055).setFill()
            NSRect(x: line.minX, y: line.minY, width: line.width, height: line.height).fill()
        }
    }
}
