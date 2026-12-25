import AppKit
import MacPulseCore
import SwiftUI
import UniformTypeIdentifiers

/// Markdown edited as it looks, in the manner of Notion's blocks. The text is
/// still the file's source: markers are hidden or drawn over, never rewritten,
/// so saving changes only what was typed.
struct MarkdownEditorView: NSViewRepresentable {
    let text: String
    /// Space around the text. No width also drops the line padding, so the text
    /// starts exactly at the view's edge.
    var inset = NSSize(width: 24, height: 18)
    /// Turns on the `/` menu, the `[]` shortcut and pictures.
    var blocks: MarkdownBlockSupport?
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

        textView.blocks = blocks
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

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.slash.close()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var onChange: (String) -> Void
        let slash = SlashMenu()
        /// A slash was just typed, so the menu may open.
        private var slashTyped = false

        init(onChange: @escaping (String) -> Void) { self.onChange = onChange }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? MarkdownTextView else { return }
            onChange(textView.string)
            // Restyling would break a character still being composed by an input method.
            if !textView.hasMarkedText() { restyle(textView) }
            if textView.blocks != nil { updateSlash(textView) }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // The caret may arrive after the text does, as with accessibility input.
            guard slash.isOpen || slashTyped, let textView = notification.object as? MarkdownTextView else { return }
            updateSlash(textView)
        }

        func textDidEndEditing(_ notification: Notification) { slash.close() }

        func textView(
            _ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString string: String?
        ) -> Bool {
            guard let textView = textView as? MarkdownTextView, textView.blocks != nil,
                  let string, textView.undoManager?.isUndoing != true,
                  textView.undoManager?.isRedoing != true else { return true }
            slashTyped = string == "/"
            if string == "]", let typed = MarkdownShortcuts.todoBracket(in: textView.string, at: range.location) {
                textView.insertText("- [ ] ", replacementRange: typed)
                return false
            }
            // Words typed after a picture start a line of their own, or they would break it.
            if !string.isEmpty, !string.hasPrefix("\n"), range.length == 0,
               let line = textView.line(at: range.location), textView.showsImage(of: line),
               range.location == NSMaxRange(line.range) {
                textView.insertText("\n" + string, replacementRange: range)
                return false
            }
            return true
        }

        private func updateSlash(_ textView: MarkdownTextView) {
            let selection = textView.selectedRange()
            guard slash.isOpen || slashTyped, selection.length == 0, !textView.hasMarkedText(),
                  let found = MarkdownShortcuts.slash(in: textView.string, caret: selection.location)
            else { return slash.close() }
            slashTyped = false
            slash.show(NoteBlock.matching(found.query), at: selection.location, in: textView) {
                [weak textView] block in
                guard let textView else { return }
                Self.insert(block, over: found.range, in: textView)
            }
        }

        private static func insert(_ block: NoteBlock, over range: NSRange, in textView: MarkdownTextView) {
            guard block == .image else {
                textView.insertText(block.source, replacementRange: range)
                textView.setSelectedRange(NSRange(location: range.location + block.caret, length: 0))
                return
            }
            textView.insertText("", replacementRange: range)
            textView.chooseImage()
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
                  let line = textView.line(at: new.location) else { return new }
            // A picture is one thing: the caret goes after it, never into its source.
            if textView.showsImage(of: line) {
                let end = NSMaxRange(line.range)
                if old.location == end, new.location < end {
                    return NSRange(location: max(0, line.range.location - 1), length: 0)
                }
                return NSRange(location: end, length: 0)
            }
            guard textView.hidesMarker(of: line),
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
            if slash.isOpen, slash.handle(selector) { return true }
            // Esc closes the task window from its description too.
            if selector == #selector(NSResponder.cancelOperation(_:)), let panel = textView.window as? WorkCardPanel {
                panel.close()
                return true
            }
            if selector == #selector(NSResponder.deleteBackward(_:)), selection.length == 0,
               let textView = textView as? MarkdownTextView, let line = textView.line(at: selection.location),
               textView.showsImage(of: line), selection.location == NSMaxRange(line.range) {
                let start = max(0, line.range.location - 1)
                textView.insertText("", replacementRange: NSRange(location: start, length: NSMaxRange(line.range) - start))
                return true
            }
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
    var blocks: MarkdownBlockSupport?
    private var images: [String: NSImage] = [:]

    /// A picture kept with the document; anything else stays as its source.
    func image(at path: String) -> NSImage? {
        if let image = images[path] { return image }
        guard let url = blocks?.imageURL(path), let image = NSImage(contentsOf: url),
              image.size.width > 0, image.size.height > 0 else { return nil }
        images[path] = image
        return image
    }

    func showsImage(of line: MarkdownLine) -> Bool {
        if case .image(let path) = line.kind { return image(at: path) != nil }
        return false
    }

    func chooseImage() {
        guard blocks != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Chọn hình để chèn vào mô tả"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        insertImage(url, name: url.deletingPathExtension().lastPathComponent)
    }

    private func insertImage(_ url: URL, name: String) {
        guard let blocks else { return }
        do {
            let path = try blocks.addImage(url)
            let alt = name.filter { !"[]()".contains($0) && !$0.isNewline }
            let text = string as NSString
            let selection = selectedRange()
            // A picture has a line to itself.
            let startsLine = selection.location == 0 || text.character(at: selection.location - 1) == 10
            let end = NSMaxRange(selection)
            let endsLine = end < text.length && text.character(at: end) == 10
            insertText(
                (startsLine ? "" : "\n") + "![\(alt)](\(path))" + (endsLine ? "" : "\n"),
                replacementRange: selection
            )
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    // MARK: - Pasting pictures

    /// A copied picture file, or picture data that comes with no words.
    private func pastedImage(from board: NSPasteboard) -> (file: URL?, data: Data?)? {
        guard blocks != nil else { return nil }
        let images: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        if let file = (board.readObjects(forClasses: [NSURL.self], options: images) as? [URL])?.first {
            return (file, nil)
        }
        guard board.string(forType: .string) == nil else { return nil }
        if let png = board.data(forType: .png) { return (nil, png) }
        let png = board.data(forType: .tiff).flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:])
        return png.map { (nil, $0) }
    }

    override func paste(_ sender: Any?) {
        guard let image = pastedImage(from: .general) else { return super.paste(sender) }
        if let file = image.file {
            insertImage(file, name: file.deletingPathExtension().lastPathComponent)
        } else if let data = image.data {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: temporary) }
            do { try data.write(to: temporary) } catch { return }
            insertImage(temporary, name: "Hình dán")
        }
    }

    /// Plain text views leave Paste off when there is only a picture.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)), pastedImage(from: .general) != nil { return true }
        return super.validateUserInterfaceItem(item)
    }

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
