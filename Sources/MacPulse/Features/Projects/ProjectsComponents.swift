import AppKit
import MacPulseCore
import SwiftUI

struct ProjectTab: View {
    let project: DevProject
    let isSelected: Bool
    /// Terminals running a command; idle ones do not count.
    let runningCount: Int
    let onSelect: () -> Void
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
                }
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .padding(.leading, 10)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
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
