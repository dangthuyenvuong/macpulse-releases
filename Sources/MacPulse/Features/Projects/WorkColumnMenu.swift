import MacPulseCore
import SwiftUI

extension WorkBoard.Column.Archive {
    var title: String {
        switch self {
        case .daily: "Mỗi ngày"
        case .weekStart: "Đầu tuần"
        case .weekEnd: "Cuối tuần (CN)"
        }
    }
}

/// The column's menu: actions, then color, rules and automation.
struct WorkColumnSettings: View {
    let column: WorkBoard.Column
    let canDelete: Bool
    let edit: ((inout WorkBoard.Column) -> Void) -> Void
    let onRename: () -> Void
    let onArchiveAll: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            group {
                WorkMenuRow(title: "Đổi tên cột", icon: "pencil", action: onRename)
                WorkMenuRow(title: "Lưu trữ tất cả thẻ", icon: "archivebox", action: onArchiveAll)
                WorkMenuRow(title: "Xóa cột", icon: "trash", tint: Theme.red, action: onDelete)
                    .disabled(!canDelete)
                    .opacity(canDelete ? 1 : 0.4)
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
            Divider()
            group("Quy tắc") {
                toggle("Kiểm tra hoàn thành tất cả công việc con", \.requireSubtasksDone)
                toggle("Cho phép tính thời gian từ cột này", \.allowTimeTracking)
                toggle("Không cho phép 1 người được nhiều task cột này", \.oneTaskPerAssignee)
                toggle("Không hiện deadline trong cột này", \.hideDeadline)
            }
            Divider()
            group("Tự động hóa") {
                HStack(spacing: 8) {
                    Text("Lưu trữ thẻ")
                    Spacer(minLength: 0)
                    Picker("Tần suất lưu trữ", selection: Binding(
                        get: { column.autoArchive ?? .weekStart },
                        set: { value in edit { $0.autoArchive = value } }
                    )) {
                        ForEach(WorkBoard.Column.Archive.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().controlSize(.small).fixedSize()
                    .disabled(column.autoArchive == nil)
                    switchControl(Binding(
                        get: { column.autoArchive != nil },
                        set: { on in
                            edit {
                                $0.autoArchive = on ? .weekStart : nil
                                $0.archivedThrough = on ? Date() : nil
                            }
                        }
                    ), label: "Lưu trữ thẻ")
                }
                toggle("Sắp xếp lại danh sách theo thứ tự deadline", \.autoSortByDeadline)
                toggle("Tự động hoàn thành khi chuyển qua cột này", \.autoCompleteOnMove)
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

    private func toggle(_ title: String, _ path: WritableKeyPath<WorkBoard.Column, Bool?>) -> some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            switchControl(Binding(
                get: { column[keyPath: path] == true },
                set: { on in edit { $0[keyPath: path] = on } }
            ), label: title)
        }
    }

    private func switchControl(_ value: Binding<Bool>, label: String) -> some View {
        Toggle(label, isOn: value)
            .labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(BoardStyle.accent)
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
