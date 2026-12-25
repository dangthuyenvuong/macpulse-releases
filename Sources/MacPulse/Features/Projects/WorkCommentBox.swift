import AppKit
import SwiftUI

/// The comment composer: a formatting bar over a text view. Formatting is
/// written as Markdown around the selection. Return sends, ⇧Return breaks a line.
struct WorkCommentBox: View {
    @Binding var text: String
    let send: () -> Void
    @State private var handle = CommentTextHandle()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                button("Đậm", "bold") { handle.wrap("**", "**") }
                button("Nghiêng", "italic") { handle.wrap("*", "*") }
                button("Gạch ngang", "strikethrough") { handle.wrap("~~", "~~") }
                button("Mã", "chevron.left.forwardslash.chevron.right") { handle.wrap("`", "`") }
                button("Liên kết", "link") { handle.wrap("[", "](https://)") }
                Rectangle().fill(Theme.divider).frame(width: 1, height: 14).padding(.horizontal, 4)
                button("Danh sách", "list.bullet") { handle.prefixLine("• ") }
                button("Danh sách số", "list.number") { handle.prefixLine("1. ") }
            }
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Viết bình luận…")
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                CommentTextView(text: $text, handle: handle, send: send)
                    .frame(minHeight: 18, maxHeight: 90)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 13))
        }
        .padding(8)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.cardBorder))
    }

    private func button(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        IconButton(title: title, icon: icon, iconSize: 12, weight: .regular, action: action)
    }
}

@MainActor
private final class CommentTextHandle {
    weak var view: NSTextView?

    func wrap(_ before: String, _ after: String) {
        guard let view else { return }
        let range = view.selectedRange()
        let selected = (view.string as NSString).substring(with: range)
        view.window?.makeFirstResponder(view)
        view.insertText(before + selected + after, replacementRange: range)
        view.setSelectedRange(NSRange(location: range.location + before.utf16.count, length: range.length))
    }

    func prefixLine(_ prefix: String) {
        guard let view else { return }
        let range = view.selectedRange()
        let line = (view.string as NSString).lineRange(for: NSRange(location: range.location, length: 0))
        view.window?.makeFirstResponder(view)
        view.insertText(prefix, replacementRange: NSRange(location: line.location, length: 0))
        view.setSelectedRange(NSRange(location: range.location + prefix.utf16.count, length: range.length))
    }
}

private struct CommentTextView: NSViewRepresentable {
    @Binding var text: String
    let handle: CommentTextHandle
    let send: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        if let view = scroll.documentView as? NSTextView {
            view.delegate = context.coordinator
            view.isRichText = false
            view.allowsUndo = true
            view.drawsBackground = false
            view.font = .systemFont(ofSize: 13)
            view.textColor = .labelColor
            view.textContainerInset = .zero
            handle.view = view
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }

    /// As tall as its text, up to the frame's limit.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let view = nsView.documentView as? NSTextView, let container = view.textContainer,
              let layout = view.layoutManager else { return nil }
        layout.ensureLayout(for: container)
        let height = layout.usedRect(for: container).height
        return CGSize(width: proposal.width ?? 260, height: min(90, max(18, height)))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CommentTextView

        init(_ parent: CommentTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { parent.text = view.string }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // While an input method is composing, Return belongs to it.
            guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText(),
                  NSApp.currentEvent?.modifierFlags.contains(.shift) != true else { return false }
            parent.send()
            return true
        }
    }
}

/// Runs the action for a click on the window behind a sheet.
struct OutsideClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) { view.action = action }

    static func dismantleNSView(_ view: Watcher, coordinator: ()) { view.stop() }

    final class Watcher: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                let clicked = event.windowNumber
                let closes = MainActor.assumeIsolated {
                    // Not while an alert is up over the sheet.
                    guard let self, let sheet = self.window, sheet.attachedSheet == nil,
                          let parent = sheet.sheetParent, parent.windowNumber == clicked else { return false }
                    self.action()
                    return true
                }
                return closes ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
