import AppKit
import MacPulseCore
import SwiftUI

/// One tab per open file. A preview tab is in italics.
struct EditorTabBar: View {
    let model: ProjectsViewModel
    let project: DevProject

    var body: some View {
        let tabs = model.tabs

        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(tabs.paths, id: \.self) { path in
                        EditorTab(
                            name: URL(fileURLWithPath: path).lastPathComponent,
                            help: path.hasPrefix(project.path + "/")
                                ? String(path.dropFirst(project.path.count + 1))
                                : path,
                            isActive: path == tabs.active,
                            isPreview: path == tabs.preview,
                            isFocused: model.focus == .editor,
                            isDirty: model.isDirty(path),
                            onSelect: {
                                model.selectTab(path)
                                if (NSApp.currentEvent?.clickCount ?? 1) > 1 { model.pinTab(path) }
                            },
                            onClose: { model.requestCloseTab(path) }
                        )
                        .id(path)
                    }
                }
            }
            .onChange(of: tabs.active) { _, path in
                if let path { proxy.scrollTo(path) }
            }
        }
        .frame(height: 32)
    }
}

private struct EditorTab: View {
    let name: String
    let help: String
    let isActive: Bool
    let isPreview: Bool
    let isFocused: Bool
    let isDirty: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(spacing: 6) {
                    FileIcon(name: name)
                    Text(name)
                        .font(.system(size: 12))
                        .italic(isPreview)
                        .lineLimit(1)
                        .frame(maxWidth: 200)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(isActive ? Color.white : Theme.secondaryText)
                .padding(.leading, 10)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            .help(help)
            .accessibilityHint(isPreview ? "Đang xem tạm" : "")

            // A dot marks unsaved text until the pointer is over the tab.
            IconButton(
                title: "Đóng",
                icon: isDirty && !isHovered ? "circle.fill" : "xmark",
                iconSize: isDirty && !isHovered ? 7 : 8,
                weight: .bold,
                side: 18,
                shortcut: isActive ? "⌘W" : nil,
                action: onClose
            )
            .padding(.horizontal, 4)
            .opacity(isActive || isHovered || isDirty ? 1 : 0.35)
            .accessibilityLabel(isDirty ? "Đóng \(name), chưa lưu" : "Đóng \(name)")
        }
        .background(isActive ? Theme.cardBackgroundStrong : isHovered ? Theme.cardBackground : .clear)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(isActive && isFocused ? Theme.selection : .clear)
                .frame(height: 2)
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.divider).frame(width: 1)
        }
        .onHover { isHovered = $0 }
    }
}
