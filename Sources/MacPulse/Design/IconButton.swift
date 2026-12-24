import SwiftUI

/// The app's icon button: no background or border at rest, a light gray square
/// while the pointer is over it, a stronger one while pressed.
struct IconButton: View {
    let title: String
    let icon: String
    var iconSize: CGFloat = 11.5
    var weight: Font.Weight = .semibold
    var tint: Color = Theme.secondaryText
    /// The side of the gray square.
    var side: CGFloat = 24
    /// Keeps the square while something the button opened is showing.
    var isActive = false
    /// Shown beside the title in the tooltip.
    var shortcut: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: weight))
        }
        .buttonStyle(Style(tint: tint, side: side, isActive: isActive))
        .tooltip(title, shortcut: shortcut)
        .accessibilityLabel(title)
    }

    private struct Style: ButtonStyle {
        let tint: Color
        let side: CGFloat
        let isActive: Bool

        func makeBody(configuration: Configuration) -> some View {
            Background(configuration: configuration, tint: tint, side: side, isActive: isActive)
        }
    }

    private struct Background: View {
        let configuration: ButtonStyleConfiguration
        let tint: Color
        let side: CGFloat
        let isActive: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(isEnabled ? tint : Theme.tertiaryText)
                .frame(width: side, height: side)
                .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }

        private var fill: Color {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return Color.white.opacity(0.16) }
            return isHovered || isActive ? Theme.cardBackgroundStrong : .clear
        }
    }
}
