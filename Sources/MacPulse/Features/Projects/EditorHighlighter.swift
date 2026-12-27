import AppKit
import MacPulseCore

/// Colors the part of the file that is on screen. The colors are temporary
/// layout attributes: they are not part of the text, so saving and undo never
/// see them, and only the visible lines take memory for them.
@MainActor
final class EditorHighlighter: NSObject {
    private let language: SyntaxLanguage?
    private weak var textView: NSTextView?
    private var tokens: [SyntaxToken] = []
    private var pending: Task<Void, Never>?

    init(language: SyntaxLanguage?) {
        self.language = language
    }

    func attach(to textView: NSTextView, in scrollView: NSScrollView) {
        guard language != nil else { return }
        self.textView = textView
        // Scrolling moves the clip view's bounds; resizing changes its frame.
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(paint), name: name, object: clip)
        }
    }

    /// Typing waits for a pause in long files, so keys stay quick.
    func textChanged() {
        guard let textView, textView.string.utf16.count > 50_000 else { return rescan() }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { self?.rescan() }
        }
    }

    func rescan() {
        guard let language, let textView else { return }
        let text = textView.string
        // A very large file would hold the app while it is read through.
        if text.utf16.count > 1_000_000 {
            pending?.cancel()
            tokens = []
            pending = Task { [weak self] in
                let found = await Task.detached(priority: .userInitiated) {
                    SyntaxHighlighter.tokens(in: text, language: language)
                }.value
                guard !Task.isCancelled else { return }
                self?.tokens = found
                self?.paint()
            }
            return
        }
        tokens = SyntaxHighlighter.tokens(in: text, language: language)
        paint()
        // A new view has no size until it has been laid out.
        DispatchQueue.main.async { [weak self] in self?.paint() }
    }

    @objc private func paint() {
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer
        else { return }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let range = layout.characterRange(
            forGlyphRange: layout.glyphRange(forBoundingRect: visible, in: container),
            actualGlyphRange: nil
        )
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)

        // Find the first token reaching into view.
        var low = 0
        var high = tokens.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(tokens[middle].range) <= range.location { low = middle + 1 } else { high = middle }
        }
        let length = textView.textStorage?.length ?? 0
        while low < tokens.count, tokens[low].range.location < NSMaxRange(range) {
            let token = tokens[low]
            // The text may have shrunk since the last scan.
            if NSMaxRange(token.range) <= length {
                layout.addTemporaryAttribute(
                    .foregroundColor, value: Self.color(token.kind), forCharacterRange: token.range
                )
            }
            low += 1
        }
    }

    private static func color(_ kind: SyntaxKind) -> NSColor {
        switch kind {
        case .comment: rgb(0x6A9955)
        case .string: rgb(0xCE9178)
        case .number: rgb(0xB5CEA8)
        case .keyword: rgb(0xC586C0)
        case .type: rgb(0x4EC9B0)
        case .function: rgb(0xDCDCAA)
        case .property: rgb(0x9CDCFE)
        case .tag: rgb(0x569CD6)
        case .attribute: rgb(0x8FC7F0)
        case .heading: rgb(0x569CD6)
        }
    }

    private static func rgb(_ value: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255,
            green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}
