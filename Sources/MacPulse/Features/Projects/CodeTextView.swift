import AppKit
import MacPulseCore
import SwiftUI

/// Monospaced plain text editor. AppKit's text view stays responsive on large
/// files, where a SwiftUI `Text` would not, and brings selection and ⌘F.
struct CodeTextView: NSViewRepresentable {
    let text: String
    /// Nil shows the text without colors.
    let language: SyntaxLanguage?
    let onChange: (String) -> Void

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var onChange: (String) -> Void
        let highlighter: EditorHighlighter
        init(language: SyntaxLanguage?, onChange: @escaping (String) -> Void) {
            highlighter = EditorHighlighter(language: language)
            self.onChange = onChange
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            onChange(textView.string)
            highlighter.textChanged()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(language: language, onChange: onChange) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasHorizontalScroller = true
        scrollView.drawsBackground = false

        if let textView = scrollView.documentView as? NSTextView {
            textView.delegate = context.coordinator
            textView.identifier = ProjectFocusRegion.editorIdentifier
            textView.allowsUndo = true
            textView.insertionPointColor = .white
            // Code must be saved exactly as typed.
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isContinuousSpellCheckingEnabled = false
            textView.smartInsertDeleteEnabled = false
            textView.isRichText = false
            textView.usesFindBar = true
            textView.isIncrementalSearchingEnabled = true
            textView.drawsBackground = false
            textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            textView.textColor = NSColor.white.withAlphaComponent(0.86)
            textView.textContainerInset = NSSize(width: 10, height: 10)

            // No line wrapping: long lines scroll sideways, as in an editor.
            let unlimited = CGFloat.greatestFiniteMagnitude
            textView.maxSize = NSSize(width: unlimited, height: unlimited)
            textView.isHorizontallyResizable = true
            textView.autoresizingMask = [.width, .height]
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: unlimited, height: unlimited)
            context.coordinator.highlighter.attach(to: textView, in: scrollView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onChange = onChange
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else {
            return
        }
        textView.string = text
        context.coordinator.highlighter.rescan()
    }
}
