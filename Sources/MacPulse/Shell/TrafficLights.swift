import AppKit
import SwiftUI

/// Moves the close, minimize and zoom buttons closer together, so they fit over
/// the rail. AppKit puts them back when it lays the title bar out, so their
/// frames are watched.
struct TrafficLights: NSViewRepresentable {
    static let leading: CGFloat = 4
    static let spacing: CGFloat = 17

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) {}

    final class Watcher: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            for button in buttons {
                button.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self, selector: #selector(place),
                    name: NSView.frameDidChangeNotification, object: button
                )
            }
            // A resize can move a button again after its notification.
            for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(placeLater), name: name, object: window)
            }
            place()
            placeLater()
        }

        @objc private func placeLater() {
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        private var buttons: [NSButton] {
            [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window?.standardWindowButton($0) }
        }

        @objc private func place() {
            for (index, button) in buttons.enumerated() {
                let x = TrafficLights.leading + CGFloat(index) * TrafficLights.spacing
                // Setting the same place again would notify for ever.
                if button.frame.origin.x != x { button.setFrameOrigin(NSPoint(x: x, y: button.frame.origin.y)) }
            }
        }
    }
}
