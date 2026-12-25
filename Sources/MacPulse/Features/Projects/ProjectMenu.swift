import MacPulseCore
import SwiftUI

/// The list behind the "+" tab button: every project opened before, then a row
/// that picks a new one.
struct ProjectMenu: View {
    let projects: [DevProject]
    let openIDs: Set<UUID>
    let selectedID: UUID?
    let onOpen: (DevProject) -> Void
    /// Offered for closed projects only.
    let onForget: (DevProject) -> Void
    let onChooseFolder: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if !projects.isEmpty {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(projects) { project in
                            ProjectMenuRow(
                                project: project,
                                isOpen: openIDs.contains(project.id),
                                isSelected: project.id == selectedID,
                                onOpen: { onOpen(project) },
                                onForget: { onForget(project) }
                            )
                        }
                    }
                    .padding(6)
                }
                // A row is 26 points; longer lists scroll.
                .frame(height: min(CGFloat(projects.count) * 27 + 11, 360))

                Rectangle()
                    .fill(Theme.divider)
                    .frame(height: 1)
            }

            OpenFolderRow(action: onChooseFolder)
                .padding(6)
        }
        .frame(width: 260)
    }
}

private struct ProjectMenuRow: View {
    let project: DevProject
    let isOpen: Bool
    let isSelected: Bool
    let onOpen: () -> Void
    let onForget: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Image(systemName: project.isWorkspace ? "square.stack.fill" : "folder.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(isOpen ? Theme.iconBlue : Theme.tertiaryText)
                        .frame(width: 16)
                    Text(project.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            // Folders may share a name.
            .help(project.path)

            if !isOpen {
                IconButton(
                    title: "Xóa khỏi lịch sử", icon: "xmark", iconSize: 8, weight: .bold, side: 18,
                    action: onForget
                )
                .padding(.trailing, 4)
                .opacity(isHovered ? 1 : 0)
            }
        }
        .background(
            isHovered ? Theme.selection : .clear,
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
        .onHover { isHovered = $0 }
    }
}

private struct OpenFolderRow: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 16)
                Text("Open folder…")
                    .font(.system(size: 12))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                isHovered ? Theme.selection : .clear,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
