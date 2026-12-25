import AppKit
import SwiftUI
import WebKit

/// Double-clicking empty space along the top zooms the window, or does what the
/// user chose in System Settings, as a standard title bar would.
struct TitleBarDoubleClick: NSViewRepresentable {
    static let height: CGFloat = 36

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) {}

    final class MonitorView: NSView {
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      event.clickCount == 2, self.isEmptyTitleBar(event.locationInWindow, in: window)
                else { return event }
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "None": return event
                case "Minimize": window.performMiniaturize(nil)
                default: window.performZoom(nil)
                }
                return nil
            }
        }

        private func isEmptyTitleBar(_ point: NSPoint, in window: NSWindow) -> Bool {
            guard point.y >= window.frame.height - TitleBarDoubleClick.height,
                  let frame = window.contentView?.superview
            else { return false }
            let view = frame.hitTest(point)
            if view is NSControl || view is NSText || view is TabDragArea.DragView { return false }
            if sequence(first: view, next: { $0?.superview }).contains(where: { $0 is WKWebView }) {
                return false
            }

            // SwiftUI buttons are not views; accessibility is what knows them.
            let screen = window.convertPoint(toScreen: point)
            var element = window.contentView?.accessibilityHitTest(screen) as? NSObject
            let controls: Set<NSAccessibility.Role> = [
                .button, .popUpButton, .menuButton, .textField, .textArea,
                .checkBox, .radioButton, .slider,
            ]
            for _ in 0..<4 {
                guard let current = element as? any NSAccessibilityProtocol else { break }
                if let role = current.accessibilityRole(), controls.contains(role) { return false }
                element = current.accessibilityParent() as? NSObject
            }
            return true
        }
    }
}
