import AppKit
import MacPulseCore

/// Sets fonts, hides markers and records what the layout manager has to draw.
@MainActor
enum MarkdownStyler {
    private static let body = NSFont.systemFont(ofSize: 14)
    private static let mono = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    private static let ink = NSColor.white.withAlphaComponent(0.86)
    private static let faint = NSColor.white.withAlphaComponent(0.35)
    /// Where the words of a list line start, after its indentation.
    private static let markerColumn: CGFloat = 24

    static var base: [NSAttributedString.Key: Any] {
        [.font: body, .foregroundColor: ink, .paragraphStyle: paragraph()]
    }

    static func apply(to textView: MarkdownTextView) {
        guard let storage = textView.textStorage,
              let layout = textView.layoutManager as? MarkdownLayoutManager
        else { return }
        let text = textView.string
        let lines = MarkdownOutline.lines(of: text)
        textView.lines = lines
        textView.styledText = text
        // Before the layout: the empty line at the end is measured with these.
        textView.typingAttributes = base

        var hidden = IndexSet()
        var decorations: [MarkdownLayoutManager.Decoration] = []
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
            case .bullet, .todo, .numbered:
                let indent = NSRange(location: line.range.location, length: line.marker.location - line.range.location)
                var width = (storage.string as NSString).substring(with: indent).size(withAttributes: [.font: body]).width
                // Every kind of marker takes the same column, so the words line up.
                var isNumbered = false
                if case .numbered = line.kind { isNumbered = true }
                // A drawn marker's characters are never seen, and `x` is wider than a space,
                // so all but the last take no room. That one keeps the height of the line.
                if !isNumbered {
                    storage.addAttribute(
                        .font, value: NSFont.systemFont(ofSize: 0.01),
                        range: NSRange(location: line.marker.location, length: line.marker.length - 1)
                    )
                }
                let shown = isNumbered ? (storage.string as NSString).substring(with: line.marker) : " "
                let shownWidth = shown.size(withAttributes: [.font: body]).width
                let spare = markerColumn - shownWidth
                width += shownWidth
                // A long number keeps its own width.
                let kern = isNumbered ? max(4, spare) : spare
                storage.addAttribute(.paragraphStyle, value: paragraph(hanging: width + kern), range: whole)
                storage.addAttribute(.kern, value: kern, range: NSRange(location: line.contentStart - 1, length: 1))
                storage.addAttribute(.foregroundColor, value: isNumbered ? faint : NSColor.clear, range: line.marker)
                if case .todo(let done) = line.kind {
                    decorations.append(.init(kind: .checkbox(done), range: line.marker))
                    // A task's description only ticks the box; a file also crosses the words out.
                    if done, textView.blocks == nil {
                        storage.addAttributes([
                            .foregroundColor: faint, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        ], range: NSRange(location: line.contentStart, length: NSMaxRange(line.range) - line.contentStart))
                    }
                } else if !isNumbered {
                    decorations.append(.init(kind: .bullet, range: line.marker))
                }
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
            case .image(let path):
                if let image = textView.image(at: path) {
                    let width = min(image.size.width, 640)
                    let height = min(360, width * image.size.height / image.size.width)
                    let style = NSMutableParagraphStyle()
                    style.minimumLineHeight = height
                    style.maximumLineHeight = height
                    style.paragraphSpacing = 8
                    // The source is kept, too small to see and on one line.
                    storage.addAttributes([
                        .font: NSFont.systemFont(ofSize: 0.1), .foregroundColor: NSColor.clear,
                        .paragraphStyle: style,
                    ], range: whole)
                    decorations.append(.init(kind: .image(image), range: line.range))
                    isCode = true
                }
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
        enum Kind { case bullet, checkbox(Bool), quote, divider, code, image(NSImage) }
        let kind: Kind
        let range: NSRange
        var isImage: Bool { if case .image = kind { true } else { false } }
    }

    var hidden = IndexSet()
    /// What the text view has selected, for tinting pictures.
    var selection = NSRange()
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

    /// The empty line at the end borrows the style of the line before it while
    /// the caret is elsewhere, so under a picture it would be as tall as that.
    override func setExtraLineFragmentRect(
        _ rect: NSRect, usedRect: NSRect, textContainer container: NSTextContainer
    ) {
        var rect = rect, used = usedRect
        rect.size.height = min(rect.height, 22)
        used.size.height = min(used.height, 22)
        super.setExtraLineFragmentRect(rect, usedRect: used, textContainer: container)
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        let shown = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let length = textStorage?.length ?? 0
        let visible = decorations.filter {
            NSMaxRange($0.range) <= length && NSIntersectionRange($0.range, shown).length > 0
        }
        for decoration in visible where !decoration.isImage { draw(decoration, at: origin) }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        // After the selection's highlight, which would cover a picture.
        for decoration in visible where decoration.isImage { draw(decoration, at: origin) }
    }

    private func draw(_ decoration: Decoration, at origin: NSPoint) {
        guard let container = textContainers.first else { return }
        let glyphs = glyphRange(forCharacterRange: decoration.range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return }
        let box = boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
        let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            .offsetBy(dx: origin.x, dy: origin.y)

        switch decoration.kind {
        case .image(let image):
            let scale = min(1, line.height / image.size.height, line.width / image.size.width)
            let frame = NSRect(x: line.minX + container.lineFragmentPadding, y: line.minY,
                               width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            // A selected picture is tinted.
            if NSIntersectionRange(selection, decoration.range).length > 0 {
                NSColor.controlAccentColor.withAlphaComponent(0.35).setFill()
                frame.fill(using: .sourceOver)
            }
        case .bullet:
            NSColor.white.withAlphaComponent(0.7).setFill()
            NSBezierPath(ovalIn: NSRect(x: box.minX + 5.5, y: box.midY - 2.5, width: 5, height: 5)).fill()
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
