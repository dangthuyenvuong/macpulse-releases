import AppKit
import MacPulseCore

/// What the block editor needs from whoever keeps the document.
struct MarkdownBlockSupport {
    /// The file behind a picture's path, or nil when it may not be shown.
    let imageURL: (String) -> URL?
    /// Keeps a copy of a picture and returns the path to write.
    let addImage: (URL) throws -> String
    /// Clears out the pictures no task mentions, except those named in the text.
    var discardUnused: (_ kept: String) -> Void = { _ in }
}

/// The list under a typed `/`. It never takes the keyboard: the text view passes
/// its arrow keys, Return and Esc on.
@MainActor
final class SlashMenu {
    private var panel: NSPanel?
    private let list = SlashList()

    var isOpen: Bool { panel != nil }

    func show(
        _ items: [NoteBlock], at caret: Int, in textView: NSTextView,
        choose: @escaping (NoteBlock) -> Void
    ) {
        guard !items.isEmpty, let window = textView.window else { return close() }
        if list.items != items { list.selected = 0 }
        list.items = items
        list.choose = { [weak self] block in
            self?.close()
            choose(block)
        }
        let size = NSSize(width: 200, height: CGFloat(items.count) * SlashList.rowHeight + 8)
        let line = textView.firstRect(forCharacterRange: NSRange(location: caret, length: 0), actualRange: nil)
        var origin = NSPoint(x: line.minX, y: line.minY - size.height - 4)
        // Above the line when there is no room below.
        if let screen = window.screen, origin.y < screen.visibleFrame.minY { origin.y = line.maxY + 4 }

        if panel == nil {
            let created = NSPanel(
                contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
            )
            created.isReleasedWhenClosed = false
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.contentView = list
            window.addChildWindow(created, ordered: .above)
            panel = created
        }
        panel?.setFrame(NSRect(origin: origin, size: size), display: true)
        list.needsDisplay = true
    }

    func close() {
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.contentView = nil
        panel.close()
        self.panel = nil
    }

    func handle(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): list.move(-1)
        case #selector(NSResponder.moveDown(_:)): list.move(1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            list.choose(list.items[list.selected])
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }
}

private final class SlashList: NSView {
    static let rowHeight: CGFloat = 26

    var items: [NoteBlock] = []
    var selected = 0
    var choose: (NoteBlock) -> Void = { _ in }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func move(_ offset: Int) {
        selected = (selected + offset + items.count) % items.count
        needsDisplay = true
    }

    private func row(at event: NSEvent) -> Int? {
        let index = Int((convert(event.locationInWindow, from: nil).y - 4) / Self.rowHeight)
        return items.indices.contains(index) ? index : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        if let index = row(at: event), index != selected {
            selected = index
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let index = row(at: event) { choose(items[index]) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.16, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        for (index, item) in items.enumerated() {
            let row = NSRect(x: 4, y: 4 + CGFloat(index) * Self.rowHeight, width: bounds.width - 8, height: Self.rowHeight)
            if index == selected {
                NSColor.white.withAlphaComponent(0.12).setFill()
                NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5).fill()
            }
            item.title.draw(at: NSPoint(x: row.minX + 10, y: row.minY + 5), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white.withAlphaComponent(0.9),
            ])
        }
    }
}
