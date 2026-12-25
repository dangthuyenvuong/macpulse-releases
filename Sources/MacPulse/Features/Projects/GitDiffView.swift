import MacPulseCore
import SwiftUI

/// The changes of one file, shown where the editor is.
struct GitDiffView: View {
    let model: ProjectsViewModel
    let selection: GitDiffSelection

    private var git: SourceControlModel { model.git }
    private var change: GitChange { selection.change }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(change.letter)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(change.color)
            Text(change.originalPath.map { "\($0) → \(change.path)" } ?? change.path)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.head)
                .textSelection(.enabled)
            Text(change.area == .staged ? "Đã stage" : change.area == .conflict ? "Xung đột" : "Chưa stage")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.tertiaryText)
            Spacer(minLength: 8)
            if change.kind != .deleted {
                IconButton(title: "Mở file", icon: "doc.text") {
                    model.openFile(selection.root + "/" + change.path)
                }
            }
            Group {
                switch change.area {
                case .staged:
                    IconButton(title: "Bỏ stage", icon: "minus") {
                        if let repository = git.repositories.first(where: { $0.root == selection.root }) {
                            git.unstage([change], in: repository)
                        }
                    }
                case .unstaged:
                    IconButton(title: "Bỏ thay đổi", icon: "arrow.uturn.backward") {
                        git.discard([change], in: selection.root)
                    }
                    IconButton(title: "Stage", icon: "plus") { git.stage([change], in: selection.root) }
                case .conflict:
                    IconButton(title: "Đánh dấu đã sửa", icon: "plus") {
                        git.stage([change], in: selection.root)
                    }
                }
            }
            .disabled(git.isBusy(selection.root))
            IconButton(title: "Đóng", icon: "xmark", shortcut: "⌘W") { git.closeDiff() }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    @ViewBuilder
    private var content: some View {
        if let error = git.diffError {
            ProjectsEmptyState(icon: "exclamationmark.triangle", title: "Không xem được thay đổi", message: error)
        } else if let diff = git.diff {
            if diff.isBinary {
                ProjectsEmptyState(icon: "doc", title: "File nhị phân", message: "Không hiển thị được khác biệt.")
            } else if diff.lines.isEmpty {
                ProjectsEmptyState(icon: "equal", title: "Nội dung không đổi",
                                   message: "File trống, chỉ đổi tên hoặc chỉ đổi quyền.")
            } else {
                lines(diff)
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    /// Long lines wrap, so the list can stay lazy.
    private func lines(_ diff: GitDiff) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(diff.lines) { line($0) }
                if diff.isTruncated {
                    Text("Thay đổi quá dài, chỉ hiển thị phần đầu.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(10)
                }
            }
            .padding(.bottom, 16)
        }
        .id(selection.root + change.id)
    }

    private func line(_ line: GitDiffLine) -> some View {
        let color: Color = switch line.kind {
        case .added: Theme.green
        case .removed: Theme.red
        case .hunk: Theme.iconBlue
        case .context, .note: .clear
        }
        let isCode = line.kind != .hunk && line.kind != .note

        return HStack(alignment: .top, spacing: 0) {
            number(line.oldNumber)
            number(line.newNumber)
            Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                .frame(width: 14)
            Text(line.text.isEmpty ? " " : String(line.text.prefix(2000)))
                .foregroundStyle(isCode ? Color.white.opacity(0.9) : Theme.secondaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11.5, design: .monospaced))
        .padding(.vertical, line.kind == .hunk ? 4 : 1)
        .background(color.opacity(line.kind == .hunk ? 0.10 : 0.16))
    }

    private func number(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "")
            .foregroundStyle(Theme.tertiaryText)
            .frame(width: 42, alignment: .trailing)
            .padding(.trailing, 4)
    }
}
