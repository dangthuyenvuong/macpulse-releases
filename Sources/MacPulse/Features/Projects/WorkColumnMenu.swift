import MacPulseCore
import SwiftUI

/// The column's menu: actions, then color.
struct WorkColumnSettings: View {
    let column: WorkBoard.Column
    let canDelete: Bool
    /// Renaming and deleting happen on space-erp.
    var locked = false
    let edit: ((inout WorkBoard.Column) -> Void) -> Void
    let onRename: () -> Void
    let onArchiveAll: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            group {
                if !locked { WorkMenuRow(title: "Đổi tên cột", icon: "pencil", action: onRename) }
                WorkMenuRow(title: "Lưu trữ tất cả thẻ", icon: "archivebox", action: onArchiveAll)
                if !locked {
                    WorkMenuRow(title: "Xóa cột", icon: "trash", tint: Theme.red, action: onDelete)
                        .disabled(!canDelete)
                        .opacity(canDelete ? 1 : 0.4)
                }
            }
            Divider()
            group("Màu cột") {
                HStack(spacing: 6) {
                    ForEach(WorkBoard.Column.Color.allCases, id: \.self) { color in
                        let active = (column.color ?? .gray) == color
                        Button { edit { $0.color = color } } label: {
                            Circle().fill(color.swatch).frame(width: 18, height: 18)
                                .overlay { if active { Circle().stroke(.white, lineWidth: 2).padding(-3) } }
                        }
                        .buttonStyle(.plain)
                        .help(color.title)
                        .accessibilityLabel(color.title)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .font(.system(size: 12))
        .frame(width: 300)
    }

    private func group(_ title: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}

/// A row in a popover menu, gray under the pointer.
struct WorkMenuRow: View {
    let title: String
    let icon: String
    var tint: Color = .primary
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16)
                Text(title)
                Spacer(minLength: 0)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .frame(minHeight: 26)
            .background(isHovered ? Theme.cardBackgroundStrong : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
