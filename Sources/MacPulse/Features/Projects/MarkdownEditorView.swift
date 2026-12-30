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
    /// When set, the view is as tall as its text (at least this) and leaves
    /// scrolling to what holds it.
    var minHeight: CGFloat?
    var memory: EditorMemory?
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
        // Suggested words get in the way of Vietnamese input tools, which delete
        // and retype what was just written.
        textView.isAutomaticTextCompletionEnabled = false
        textView.inlinePredictionType = .no
        textView.textContainerInset = inset
        // A small inset keeps the caret at the start of a line from being cut off.
        if inset.width < 8 { container.lineFragmentPadding = 0 }
        textView.isVerticallyResizable = true
        textView.autoresizingMask = .width
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude
        )

        let scrollView = minHeight == nil ? NSScrollView() : GrowingScrollView()
        scrollView.hasVerticalScroller = minHeight == nil
        // The window's title bar would otherwise push the text of a growing view down.
        scrollView.automaticallyAdjustsContentInsets = minHeight == nil
        scrollView.drawsBackground = false
        scrollView.documentView = textView

        textView.blocks = blocks
        textView.updateDragTypeRegistration()
        textView.string = text
        context.coordinator.known = text
        context.coordinator.restyle(textView)
        context.coordinator.memory = memory
        memory?.restore(scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onChange = onChange
        defer { if minHeight != nil { scrollView.invalidateIntrinsicContentSize() } }
        // Only a change from outside is put in. While an input method composes a
        // word the view is ahead of `text`, and writing that back erased the word.
        guard let textView = scrollView.documentView as? MarkdownTextView, text != context.coordinator.known
        else { return }
        context.coordinator.known = text
        guard textView.string != text else { return }
        textView.string = text
        context.coordinator.restyle(textView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let minHeight, let width = proposal.width, width > 0, width.isFinite,
              let textView = nsView.documentView as? MarkdownTextView,
              let layout = textView.layoutManager, let container = textView.textContainer else { return nil }
        textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height) + inset.height * 2
        return CGSize(width: width, height: max(minHeight, height))
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.memory?.keep(scrollView)
        coordinator.slash.close()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var onChange: (String) -> Void
        /// The text last handed to or taken from whoever holds this view.
        var known = ""
        let slash = SlashMenu()
        var memory: EditorMemory?
        /// A slash was just typed, so the menu may open.
        private var slashTyped = false

        init(onChange: @escaping (String) -> Void) { self.onChange = onChange }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? MarkdownTextView else { return }
            known = textView.string
            onChange(textView.string)
            // Restyling would break a character still being composed by an input method.
            if !textView.hasMarkedText() { restyle(textView) }
            textView.followCaret()
            if textView.blocks != nil { updateSlash(textView) }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // Part of a picture's line would be painted over without the picture.
            if let view = notification.object as? NSTextView {
                (view.layoutManager as? MarkdownLayoutManager)?.selection = view.selectedRange()
                view.needsDisplay = true
            }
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

        /// New text never takes the look of its neighbour, such as the height of
        /// a picture's line; restyling gives it its own.
        func textView(
            _ textView: NSTextView, shouldChangeTypingAttributes old: [String: Any],
            toAttributes new: [NSAttributedString.Key: Any]
        ) -> [NSAttributedString.Key: Any] {
            MarkdownStyler.base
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

/// Never scrolls itself, so the wheel moves what holds it.
private final class GrowingScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }

    /// The text is given its width before this view has one, and the resizing
    /// that follows would add the two together and cut the lines off.
    override func tile() {
        super.tile()
        guard let text = documentView, contentSize.width > 0, text.frame.width != contentSize.width else { return }
        text.setFrameSize(NSSize(width: contentSize.width, height: text.frame.height))
        contentView.scroll(to: NSPoint(x: 0, y: contentView.bounds.origin.y))
    }
}

final class MarkdownTextView: NSTextView {
    var lines: [MarkdownLine] = []
    /// The text `lines` was read from. In the middle of an edit, and while an
    /// input method composes, the two differ.
    var styledText = ""
    var blocks: MarkdownBlockSupport?
    private var images: [String: NSImage] = [:]

    /// Ending a composition changes no characters, so nothing else reports it.
    override func unmarkText() {
        let composing = hasMarkedText()
        super.unmarkText()
        if composing { didChangeText() }
    }

    /// A picture kept with the document; anything else stays as its source.
    func image(at path: String) -> NSImage? {
        if let image = images[path] { return image }
        guard let url = blocks?.imageURL(path), let image = NSImage(contentsOf: url),
              image.size.width > 0, image.size.height > 0 else { return nil }
        images[path] = image
        return image
    }

    /// A view that grows with its text has to ask what holds it to show the caret,
    /// once it has been given its new height.
    func followCaret() {
        guard enclosingScrollView is GrowingScrollView else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let layout = layoutManager, let container = textContainer,
                  let outer = enclosingScrollView?.superview else { return }
            // From the layout, not the screen: the caret is usually out of sight.
            layout.ensureLayout(for: container)
            let caret = selectedRange().location
            let line = caret == (string as NSString).length && !layout.extraLineFragmentRect.isEmpty
                ? layout.extraLineFragmentRect
                : layout.lineFragmentRect(
                    forGlyphAt: min(layout.glyphIndexForCharacter(at: caret), max(0, layout.numberOfGlyphs - 1)),
                    effectiveRange: nil
                )
            let rect = convert(line.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y), to: outer)
            outer.scrollToVisible(rect.insetBy(dx: 0, dy: -8))
        }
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
        if let file = pictureFiles(on: board).first { return (file, nil) }
        guard board.string(forType: .string) == nil else { return nil }
        if let png = board.data(forType: .png) { return (nil, png) }
        let png = board.data(forType: .tiff).flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:])
        return png.map { (nil, $0) }
    }

    // MARK: - Copying pictures

    /// The picture's file, when the selection is one picture and nothing else.
    private var selectedPicture: URL? {
        let selection = selectedRange()
        guard selection.length > 0, NSMaxRange(selection) <= (string as NSString).length else { return nil }
        let chosen = (string as NSString).substring(with: selection).trimmingCharacters(in: .newlines)
        let found = MarkdownOutline.lines(of: chosen)
        guard found.count == 1, case .image(let path) = found[0].kind else { return nil }
        return blocks?.imageURL(path)
    }

    /// Puts the selected picture itself on the pasteboard, so it can be pasted
    /// anywhere. False when the selection is not just a picture.
    func copyPicture(to board: NSPasteboard) -> Bool {
        guard let url = selectedPicture, let image = NSImage(contentsOf: url) else { return false }
        board.clearContents()
        return board.writeObjects([image])
    }

    override func copy(_ sender: Any?) {
        if !copyPicture(to: .general) { super.copy(sender) }
    }

    override func cut(_ sender: Any?) {
        guard copyPicture(to: .general) else { return super.cut(sender) }
        insertText("", replacementRange: selectedRange())
    }

    // MARK: - Dropping pictures

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + (blocks == nil ? [] : [.fileURL, .png, .tiff])
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        pastedImage(from: sender.draggingPasteboard) == nil ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        // The caret is still moved along, to show where the picture will go.
        let operation = super.draggingUpdated(sender)
        return pastedImage(from: sender.draggingPasteboard) == nil ? operation : .copy
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        pastedImage(from: sender.draggingPasteboard) != nil || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        guard pastedImage(from: board) != nil else { return super.performDragOperation(sender) }
        window?.makeFirstResponder(self)
        let point = convert(sender.draggingLocation, from: nil)
        setSelectedRange(NSRange(location: dropLocation(at: point), length: 0))
        let files = pictureFiles(on: board)
        if files.isEmpty {
            insertPicture(from: board)
        } else {
            for file in files { insertImage(file, name: file.deletingPathExtension().lastPathComponent) }
        }
        return true
    }

    /// Before the line it is dropped on the start of, else after it: a picture
    /// never cuts a line in two.
    private func dropLocation(at point: NSPoint) -> Int {
        let text = string as NSString
        let index = characterIndexForInsertion(at: point)
        var start = 0, end = 0
        text.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: index, length: 0))
        return index == start ? start : end
    }

    private func pictureFiles(on board: NSPasteboard) -> [URL] {
        let images: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        return board.readObjects(forClasses: [NSURL.self], options: images) as? [URL] ?? []
    }

    override func paste(_ sender: Any?) {
        guard pastedImage(from: .general) != nil else { return super.paste(sender) }
        insertPicture(from: .general)
    }

    private func insertPicture(from board: NSPasteboard) {
        guard let image = pastedImage(from: board) else { return }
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

    /// Nil when the lines are out of date: their ranges would send the caret, or
    /// an edit, into a picture that has since moved.
    func line(at location: Int) -> MarkdownLine? {
        guard (string as NSString).isEqual(to: styledText) else { return nil }
        return lines.last { $0.range.location <= location }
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
