import MacPulseCore
import SwiftUI

/// The folders leading to the open file, and for Markdown the two ways to see it.
struct EditorPathBar: View {
    let model: ProjectsViewModel
    let project: DevProject
    let path: String

    private var parts: [String] {
        let relative = path.hasPrefix(project.path + "/")
            ? String(path.dropFirst(project.path.count + 1))
            : path
        return relative.split(separator: "/").map(String.init)
    }

    var body: some View {
        HStack(spacing: 8) {
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(Theme.tertiaryText)
                            }
                            if index == parts.count - 1 {
                                FileIcon(name: part)
                            }
                            Text(part)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                                .fixedSize()
                                .id(index)
                        }
                    }
                    .foregroundStyle(Theme.secondaryText)
                }
                // The file name matters most, so a long path shows its end.
                .onAppear { scroller.scrollTo(parts.count - 1) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Đường dẫn: \(parts.joined(separator: ", "))")

            if SyntaxLanguage.isMarkdown(path) {
                HStack(spacing: 2) {
                    mode("Preview", isSource: false)
                    mode("Markdown", isSource: true)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
    }

    private func mode(_ title: String, isSource: Bool) -> some View {
        ModeButton(title: title, isSelected: model.showsMarkdownSource(path) == isSource) {
            model.setMarkdownSource(isSource, for: path)
        }
    }
}

private struct ModeButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(
                    isSelected ? Theme.cardBackgroundStrong : isHovered ? Theme.cardBackground : .clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
