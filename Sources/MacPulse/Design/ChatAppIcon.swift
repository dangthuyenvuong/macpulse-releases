import AppKit
import MacPulseCore
import SwiftUI

/// The installed app's own icon, which tells Claude from ChatGPT at a glance.
struct ChatAppIcon: View {
    let app: ChatApp
    var size: CGFloat = 18

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
        if let image = AppIconCache.shared.icon(for: url?.path) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.8))
                .frame(width: size, height: size)
        }
    }
}

/// `ChatAppIcon` swelling and settling while the app works. Drawn with Core
/// Animation, so moving for as long as the work does costs no redraws.
struct BreathingChatIcon: NSViewRepresentable {
    let app: ChatApp
    var size: CGFloat = 18

    func makeNSView(context: Context) -> IconView { IconView() }

    func updateNSView(_ view: IconView, context: Context) {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
        view.image = AppIconCache.shared.icon(for: url?.path)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: IconView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    final class IconView: NSView {
        private let icon = CALayer()

        var image: NSImage? {
            didSet { if image !== oldValue { needsLayout = true } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            // The icon swells a little past its place.
            clipsToBounds = false
            layer?.masksToBounds = false
            layer?.addSublayer(icon)
        }

        required init?(coder: NSCoder) { nil }

        /// Clicks go to the card underneath.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            breathe()
        }

        /// A layer drops its animations when it leaves the window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { breathe() }
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            breathe()
        }

        private func breathe() {
            guard bounds.width > 0, bounds.height > 0 else { return }
            let scale = window?.backingScaleFactor ?? 2
            icon.frame = bounds
            icon.contentsScale = scale
            icon.contents = image?.layerContents(forContentsScale: scale)

            let swell = CABasicAnimation(keyPath: "transform.scale")
            swell.fromValue = 0.82
            swell.toValue = 1.18
            let glow = CABasicAnimation(keyPath: "opacity")
            glow.fromValue = 0.65
            glow.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [swell, glow]
            group.duration = 0.7
            group.autoreverses = true
            group.repeatCount = .infinity
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            group.isRemovedOnCompletion = false
            icon.add(group, forKey: "breathe")
        }
    }
}
