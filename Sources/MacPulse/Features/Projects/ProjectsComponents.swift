import AppKit
import MacPulseCore
import SwiftUI

struct ProjectTab: View {
    let project: DevProject
    let isSelected: Bool
    /// Terminals running a command; idle ones do not count.
    let runningCount: Int
    let chats: ChatCounts
    let onSelect: () -> Void
    /// The pointer's distance from the window's left edge while the tab is dragged.
    let onDrag: (CGFloat) -> Void
    let onRemove: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onSelect) {
                HStack(spacing: 6) {
                    Image(systemName: project.isWorkspace ? "square.stack.fill" : "folder.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(isSelected ? Theme.iconBlue : Theme.tertiaryText)
                    Text(project.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: 180)
                        .fixedSize(horizontal: true, vertical: false)
                    if runningCount > 0 {
                        Text("\(runningCount)")
                            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(Color.white)
                            // A circle for one digit, a capsule for more.
                            .padding(.horizontal, 3)
                            .frame(minWidth: 13, minHeight: 13)
                            .background(Color.green, in: Capsule())
                            .help("\(runningCount) terminal đang chạy lệnh")
                            .accessibilityLabel("\(runningCount) terminal đang chạy lệnh")
                    }
                    if chats.waiting > 0 {
                        WaitingBadge(count: chats.waiting)
                            .help("\(chats.waiting) chat chờ trả lời")
                            .accessibilityLabel("\(chats.waiting) chat chờ trả lời")
                    }
                    if chats.busy > 0 {
                        BusyBadge(count: chats.busy)
                            .help("\(chats.busy) chat đang chạy")
                            .accessibilityLabel("\(chats.busy) chat đang chạy")
                    }
                    if chats.unread > 0 {
                        CountBadge(count: chats.unread, color: Theme.selection)
                            .help("\(chats.unread) chat chưa xem")
                            .accessibilityLabel("\(chats.unread) chat chưa xem")
                    }
                }
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .padding(.leading, 10)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .overlay { TabDragArea(onPress: onSelect, onDrag: onDrag) }
            .help(project.path)

            IconButton(
                title: "Gỡ khỏi danh sách", icon: "xmark", iconSize: 8, weight: .bold, side: 18,
                action: onRemove
            )
            .padding(.trailing, 3)
            .opacity(isSelected || isHovered ? 1 : 0.35)
            .accessibilityLabel("Gỡ \(project.name) khỏi danh sách")
        }
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Theme.cardBackgroundStrong : isHovered ? Theme.cardBackground : .clear)
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Hiện trong Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([project.url])
            }
            Button("Gỡ khỏi danh sách", action: onRemove)
        }
    }
}

/// A small number in a circle, or a capsule for more than one digit.
struct CountBadge: View {
    let count: Int
    let color: Color

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
            .foregroundStyle(Color.white)
            .padding(.horizontal, 3)
            .frame(minWidth: 13, minHeight: 13)
            .background(color, in: Capsule())
    }
}

/// The count of chats waiting for an answer, marked with a question so it does
/// not read as one more unread or running count.
struct WaitingBadge: View {
    let count: Int

    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: "questionmark")
                .font(.system(size: 7.5, weight: .heavy))
            if count > 1 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 8.5, weight: .bold).monospacedDigit())
            }
        }
        .foregroundStyle(Color.black)
        .padding(.horizontal, 3)
        .frame(minWidth: 13, minHeight: 13)
        .background(Theme.yellow, in: Capsule())
        .attentionPulse()
    }
}

extension View {
    /// Ripples behind a mark that waits for the user. Nothing moves with
    /// "reduce motion" on.
    func attentionPulse() -> some View {
        modifier(AttentionPulse())
    }
}

private struct AttentionPulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if !reduceMotion {
                PulseHalo().allowsHitTesting(false)
            }
        }
    }
}

/// Core Animation as well, for the same reason as `BusyRing`.
private struct PulseHalo: NSViewRepresentable {
    func makeNSView(context: Context) -> HaloView { HaloView() }
    func updateNSView(_ view: HaloView, context: Context) {}

    final class HaloView: NSView {
        private let waves = [CALayer(), CALayer()]

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            // The waves spread past the mark they sit behind.
            clipsToBounds = false
            layer?.masksToBounds = false
            for wave in waves {
                wave.backgroundColor = NSColor(Theme.yellow).cgColor
                wave.opacity = 0
                layer?.addSublayer(wave)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            pulse()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { pulse() }
        }

        private func pulse() {
            guard bounds.width > 0, bounds.height > 0 else { return }
            let period = 1.4
            for (index, wave) in waves.enumerated() {
                wave.frame = bounds
                wave.cornerRadius = min(bounds.width, bounds.height) / 2

                let grow = CABasicAnimation(keyPath: "transform.scale")
                grow.fromValue = 1
                grow.toValue = 2.1
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.75
                fade.toValue = 0
                let group = CAAnimationGroup()
                group.animations = [grow, fade]
                group.duration = period
                group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                group.repeatCount = .infinity
                // Half a turn apart, so one is always on the way out.
                group.timeOffset = period / 2 * Double(index)
                group.isRemovedOnCompletion = false
                wave.add(group, forKey: "pulse")
            }
        }
    }
}

/// The count of chats being worked on, with an arc running around it.
struct BusyBadge: View {
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CountBadge(count: count, color: Theme.chatBusy)
            .overlay {
                if !reduceMotion {
                    BusyRing()
                        .padding(-2.5)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Drawn with Core Animation, so turning forever costs the app no redraws.
private struct BusyRing: NSViewRepresentable {
    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) {}

    final class RingView: NSView {
        private let ring = CAShapeLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            ring.fillColor = nil
            ring.strokeColor = NSColor(Theme.chatBusy).cgColor
            ring.lineWidth = 1.5
            ring.lineCap = .round
            layer?.addSublayer(ring)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            spin()
        }

        /// A layer drops its animations when it leaves the window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { spin() }
        }

        /// The gap travels along the outline, a circle or a capsule alike.
        private func spin() {
            let rect = bounds.insetBy(dx: ring.lineWidth / 2, dy: ring.lineWidth / 2)
            guard rect.width > 0, rect.height > 0 else { return }
            let radius = min(rect.width, rect.height) / 2
            let length = 2 * .pi * radius + 2 * abs(rect.width - rect.height)
            ring.frame = bounds
            ring.path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ring.lineDashPattern = [NSNumber(value: length * 0.65), NSNumber(value: length * 0.35)]

            let turn = CABasicAnimation(keyPath: "lineDashPhase")
            turn.fromValue = 0
            // Downwards on the right, which is clockwise on screen.
            turn.toValue = length
            turn.duration = 1
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            ring.add(turn, forKey: "spin")
        }
    }
}

/// Takes the left button over a tab: a press selects it and a drag moves it.
/// A real view, because dragging in the title bar would otherwise move the window.
struct TabDragArea: NSViewRepresentable {
    let onPress: () -> Void
    let onDrag: (CGFloat) -> Void

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {
        view.onPress = onPress
        view.onDrag = onDrag
    }

    final class DragView: NSView {
        var onPress: () -> Void = {}
        var onDrag: (CGFloat) -> Void = { _ in }
        private var startX: CGFloat?
        private var isDragging = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// Right clicks, hovering and scrolling stay with the tab underneath.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.type == .leftMouseDown,
                  !event.modifierFlags.contains(.control)
            else { return nil }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            startX = event.locationInWindow.x
            isDragging = false
            onPress()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let startX else { return }
            let x = event.locationInWindow.x
            // A shaky click is not a drag.
            guard isDragging || abs(x - startX) > 4 else { return }
            isDragging = true
            autoscroll(with: event)
            onDrag(x)
        }

        override func mouseUp(with event: NSEvent) {
            startX = nil
        }
    }
}

/// The one empty state used across the Projects screen.
struct ProjectsEmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .medium))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 11.5))
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
        }
        .foregroundStyle(Theme.secondaryText)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
