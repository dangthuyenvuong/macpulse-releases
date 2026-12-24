import SwiftUI

/// A tooltip drawn inside the window, with the shortcut beside it. The system
/// one is a window of its own, which can open off screen with several displays.
extension View {
    func tooltip(_ text: String, shortcut: String? = nil) -> some View {
        modifier(TooltipSource(content: TooltipContent(text: text, shortcut: shortcut)))
    }

    /// Put once on the root of a window or sheet; it draws the tooltips inside.
    func tooltipHost() -> some View {
        overlayPreferenceValue(TooltipKey.self) { tooltip in
            GeometryReader { proxy in
                if let tooltip {
                    TooltipPlacement(target: proxy[tooltip.anchor]) {
                        TooltipBubble(content: tooltip.content)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

private struct TooltipContent: Equatable {
    let text: String
    let shortcut: String?
}

private struct Tooltip {
    let content: TooltipContent
    let anchor: Anchor<CGRect>
}

private struct TooltipKey: PreferenceKey {
    static var defaultValue: Tooltip? { nil }

    static func reduce(value: inout Tooltip?, nextValue: () -> Tooltip?) {
        value = nextValue() ?? value
    }
}

private struct TooltipSource: ViewModifier {
    let content: TooltipContent
    @State private var isShowing = false
    @State private var delay: Task<Void, Never>?

    func body(content view: Content) -> some View {
        view
            .onHover { isInside in
                delay?.cancel()
                isShowing = false
                guard isInside else { return }
                delay = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    if !Task.isCancelled { isShowing = true }
                }
            }
            // A click has its own result to look at.
            .simultaneousGesture(TapGesture().onEnded {
                delay?.cancel()
                isShowing = false
            })
            .anchorPreference(key: TooltipKey.self, value: .bounds) { anchor in
                isShowing ? Tooltip(content: content, anchor: anchor) : nil
            }
            .onDisappear {
                delay?.cancel()
                isShowing = false
            }
    }
}

private struct TooltipBubble: View {
    let content: TooltipContent

    var body: some View {
        HStack(spacing: 8) {
            Text(content.text)
                .foregroundStyle(.white)
            if let shortcut = content.shortcut {
                Text(shortcut)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }
}

/// Centers the bubble under its target, above it near the bottom edge, and
/// keeps it inside the window.
private struct TooltipPlacement: Layout {
    let target: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bubble = subviews.first else { return }
        let size = bubble.sizeThatFits(.unspecified)
        let gap: CGFloat = 5
        let x = min(max(target.midX - size.width / 2, 6), bounds.width - size.width - 6)
        let below = target.maxY + gap
        let y = below + size.height + 6 <= bounds.height ? below : target.minY - gap - size.height
        bubble.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: .unspecified)
    }
}
