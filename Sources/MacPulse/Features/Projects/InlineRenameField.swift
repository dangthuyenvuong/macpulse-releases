import AppKit
import SwiftUI

/// A name edited where it is shown. Return or a click anywhere else keeps it,
/// Escape leaves it as it was.
struct InlineRenameField: NSViewRepresentable {
    let name: String
    /// Called once, with what was typed; nil when it was given up.
    let onEnd: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onEnd: onEnd) }

    func makeNSView(context: Context) -> Field {
        let field = Field(string: name)
        field.font = .systemFont(ofSize: 12)
        field.textColor = .white
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.45)
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.field = field
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.onEnd = onEnd
    }

    static func dismantleNSView(_ field: Field, coordinator: Coordinator) {
        // The row went away, as on picking another project: keep the name.
        let text = field.stringValue
        coordinator.stopWatching()
        DispatchQueue.main.async { coordinator.end(text) }
    }

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeKey()
                window.makeFirstResponder(self)
                (self.coordinator)?.watch()
                self.currentEditor()?.selectAll(nil)
            }
        }

        private var coordinator: Coordinator? { delegate as? Coordinator }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onEnd: (String?) -> Void
        weak var field: Field?
        private var ended = false
        private var monitor: Any?
        private var observer: (any NSObjectProtocol)?
        private var started = Date()

        init(onEnd: @escaping (String?) -> Void) { self.onEnd = onEnd }

        func watch() {
            guard monitor == nil, !ended else { return }
            started = Date()
            // A click on something that takes no focus would not end the editing.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                let window = event.window
                let point = event.locationInWindow
                MainActor.assumeIsolated {
                    guard let self, let field = self.field else { return }
                    if window !== field.window || !field.bounds.contains(field.convert(point, from: nil)) {
                        self.end(field.stringValue)
                    }
                }
                return event
            }
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    // The chat app may still be coming forward from the first click.
                    guard let self, let field = self.field, Date().timeIntervalSince(self.started) > 3
                    else { return }
                    self.end(field.stringValue)
                }
            }
        }

        func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            monitor = nil
            observer = nil
        }

        func end(_ name: String?) {
            guard !ended else { return }
            ended = true
            stopWatching()
            onEnd(name)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): end(control.stringValue)
            case #selector(NSResponder.cancelOperation(_:)): end(nil)
            default: return false
            }
            return true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            if let field { end(field.stringValue) }
        }
    }
}
