import AppKit
import MacPulseCore
import SwiftUI

/// Markdown edited as it looks, in the manner of Notion's blocks. The text is
/// still the file's source: markers are hidden or drawn over, never rewritten,
/// so saving changes only what was typed.
struct MarkdownEditorView: NSViewRepresentable {
    let text: String
    /// Space around the text. No width also drops the line padding, so the text
    /// starts exactly at the view's edge.
    var inset = NSSize(width: 24, height: 18)
    let onChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = MarkdownLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(
            size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        )
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let textView = MarkdownTextView(frame: .zero, textContainer: container)
        textView.identifier = ProjectFocusRegion.editorIdentifier
        textView.delegate = context.coordinator
        textView.allowsUndo = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.insertionPointColor = .white
        textView.usesFindBar = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.textContainerInset = inset
        if inset.width == 0 { container.lineFragmentPadding = 0 }
        textView.isVerticallyResizable = true
        textView.autoresizingMask = .width
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude
        )

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.documentView = textView

        textView.string = text
        context.coordinator.restyle(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onChange = onChange
        guard let textView = scrollView.documentView as? MarkdownTextView, textView.string != text else {
            return
        }
        textView.string = text
        context.coordinator.restyle(textView)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var onChange: (String) -> Void
        init(onChange: @escaping (String) -> Void) { self.onChange = onChange }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? MarkdownTextView else { return }
            onChange(textView.string)
            // Restyling would break a character still being composed by an input method.
            if !textView.hasMarkedText() { restyle(textView) }
        }

        func restyle(_ textView: MarkdownTextView) {
            MarkdownStyler.apply(to: textView)
        }

        /// Keeps the caret out of hidden markers.
        func textView(
            _ textView: NSTextView,
            willChangeSelectionFromCharacterRange old: NSRange,
            toCharacterRange new: NSRange
        ) -> NSRange {
            guard new.length == 0, let textView = textView as? MarkdownTextView,
                  let line = textView.line(at: new.location), textView.hidesMarker(of: line),
                  new.location >= line.marker.location, new.location < line.contentStart
            else { return new }
            // Moving left out of a block's text goes to the end of the line above.
            if old.location == line.contentStart, new.location < old.location, line.range.location > 0 {
                return NSRange(location: line.range.location - 1, length: 0)
            }
            return NSRange(location: line.contentStart, length: 0)
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let selection = textView.selectedRange()
            guard selection.length == 0, let textView = textView as? MarkdownTextView,
                  let line = textView.line(at: selection.location), line.marker.length > 0
            else { return false }

            // Backspace at the start of a block turns it back into plain text.
            if selector == #selector(NSResponder.deleteBackward(_:)), selection.location == line.contentStart {
                textView.insertText("", replacementRange: line.marker)
                return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)), let next = line.continuation,
               selection.location >= line.contentStart {
                if line.hasContent {
                    let source = textView.string as NSString
                    let indent = source.substring(with: NSRange(
                        location: line.range.location, length: line.marker.location - line.range.location
                    ))
                    textView.insertText("\n" + indent + next, replacementRange: selection)
                } else {
                    // Return on an empty item ends the list.
                    textView.insertText("", replacementRange: line.range)
                }
                return true
            }
            return false
        }
    }
}

final class MarkdownTextView: NSTextView {
    var lines: [MarkdownLine] = []

    func line(at location: Int) -> MarkdownLine? {
        lines.last { $0.range.location <= location }
    }

    /// A heading or quote marker disappears once there is text after it.
    func hidesMarker(of line: MarkdownLine) -> Bool {
        switch line.kind {
        case .heading, .quote: line.hasContent
        default: false
        }
    }

    /// A click on a checkbox ticks it.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let layout = layoutManager, let container = textContainer {
            for line in lines {
                guard case .todo(let done) = line.kind, NSMaxRange(line.marker) <= (string as NSString).length
                else { continue }
                let glyphs = layout.glyphRange(forCharacterRange: line.marker, actualCharacterRange: nil)
                let box = layout.boundingRect(forGlyphRange: glyphs, in: container)
                    .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                if box.contains(point) {
                    let selection = selectedRange()
                    insertText(
                        done ? " " : "x",
                        replacementRange: NSRange(location: line.marker.location + 3, length: 1)
                    )
                    setSelectedRange(selection)
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }
}
