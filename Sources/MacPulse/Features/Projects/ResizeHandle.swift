import AppKit
import SwiftUI

/// The line between two parts of the layout, dragged to resize one of them.
/// It takes one point of layout but catches the pointer well beyond that, and
/// turns blue while the pointer is on it.
struct ResizeHandle: View {
    enum Kind {
        /// A vertical line that sets the width of what is left of it.
        case width
        /// A horizontal line that sets the height of what is below it.
        case height
    }

    private static let grabThickness: CGFloat = 12

    let kind: Kind
    @Binding var size: Double
    let range: ClosedRange<Double>
    @State private var isActive = false

    var body: some View {
        let isWidth = kind == .width

        Rectangle()
            .fill(Theme.divider)
            .frame(width: isWidth ? 1 : nil, height: isWidth ? nil : 1)
            .overlay {
                Rectangle()
                    .fill(Theme.selection)
                    .frame(width: isWidth ? 3 : nil, height: isWidth ? nil : 3)
                    .opacity(isActive ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: isActive)
                    .allowsHitTesting(false)
            }
            .overlay {
                GrabArea(kind: kind, size: $size, range: range, isActive: $isActive)
                    .frame(
                        width: isWidth ? Self.grabThickness : nil,
                        height: isWidth ? nil : Self.grabThickness
                    )
            }
            // Above the neighbours, so their views do not take the pointer.
            .zIndex(1)
    }
}

/// A real AppKit view: the terminal and editor beside the line are AppKit views
/// too, and would otherwise win the mouse from a SwiftUI gesture.
private struct GrabArea: NSViewRepresentable {
    let kind: ResizeHandle.Kind
    @Binding var size: Double
    let range: ClosedRange<Double>
    @Binding var isActive: Bool

    func makeNSView(context: Context) -> GrabView { GrabView() }

    func updateNSView(_ view: GrabView, context: Context) {
        view.cursor = kind == .width ? .resizeLeftRight : .resizeUpDown
        view.isWidth = kind == .width
        view.currentSize = min(max(size, range.lowerBound), range.upperBound)
        view.onResize = { size = min(max($0, range.lowerBound), range.upperBound) }
        view.onActive = { isActive = $0 }
    }

    /// The blue line and the resize cursor are switched together, in one place,
    /// and only where a click would really start a drag.
    final class GrabView: NSView {
        var cursor = NSCursor.arrow
        var isWidth = true
        var currentSize = 0.0
        var onResize: (Double) -> Void = { _ in }
        var onActive: (Bool) -> Void = { _ in }
        private var start: (point: NSPoint, size: Double)?
        private var isActive = false
        private var monitor: Any?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            setActive(false)
            start = nil
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // The editor and terminal beside the line set their own cursor as
            // the pointer moves; while it is on the line they must not hear it.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .cursorUpdate]) { [weak self] event in
                guard let self, event.window === self.window, self.start == nil else { return event }
                self.update(at: event.locationInWindow)
                return self.isActive ? nil : event
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                owner: self
            ))
        }

        override func mouseEntered(with event: NSEvent) { update(at: event.locationInWindow) }

        override func mouseExited(with event: NSEvent) {
            // A drag may outrun the line for a moment.
            if start == nil { setActive(false) }
        }

        override func mouseDown(with event: NSEvent) {
            start = (event.locationInWindow, currentSize)
            setActive(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            cursor.set()
            // Window coordinates grow to the right and upwards.
            let moved = isWidth
                ? event.locationInWindow.x - start.point.x
                : event.locationInWindow.y - start.point.y
            onResize(start.size + moved)
        }

        override func mouseUp(with event: NSEvent) {
            start = nil
            let point = event.locationInWindow
            // After the layout has moved the line to its new place.
            DispatchQueue.main.async { [weak self] in self?.update(at: point) }
        }

        private func isUnderPointer(_ point: NSPoint) -> Bool {
            window?.contentView?.superview?.hitTest(point) === self
        }

        private func update(at point: NSPoint) {
            setActive(isUnderPointer(point))
        }

        private func setActive(_ active: Bool) {
            if active { cursor.set() }
            guard active != isActive else { return }
            isActive = active
            if active {
                // Otherwise a neighbour's cursor rectangle wins the cursor back.
                window?.disableCursorRects()
            } else {
                window?.enableCursorRects()
                NSCursor.arrow.set()
            }
            onActive(active)
        }
    }
}
