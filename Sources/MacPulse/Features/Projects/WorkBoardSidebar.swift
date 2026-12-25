import MacPulseCore
import SwiftUI

/// The boards of a project, in the left column.
struct WorkBoardSidebar: View {
    let model: ProjectsViewModel
    @State private var naming = false
    @State private var target: WorkBoard?
    @State private var name = ""
    @State private var deleting = false
    @State private var archiveOf: WorkBoard?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(model.workBoards?.boards ?? []) { row($0) }
            }
        }
        // The empty part below the list takes a right click too.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu { newBoardButton }
        .padding(.horizontal, 8)
        .alert(target == nil ? "Tạo bảng" : "Đổi tên bảng", isPresented: $naming) {
            TextField("Tên bảng", text: $name)
            Button("Hủy", role: .cancel) {}
            Button("Lưu") {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { return }
                model.updateBoards { data in
                    if let target, let i = data.boards.firstIndex(where: { $0.id == target.id }) {
                        data.boards[i].name = value
                    } else { data.add(value) }
                }
            }
        }
        .alert("Xóa bảng “\(target?.name ?? "")” và tất cả công việc?", isPresented: $deleting) {
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) {
                if let target { model.updateBoards { $0.remove(target.id) } }
            }
        }
        .sheet(item: $archiveOf) { WorkArchiveSheet(model: model, boardID: $0.id) { archiveOf = nil } }
    }

    private var newBoardButton: some View {
        Button("Tạo bảng mới…") { ask(nil) }
            .disabled(model.workBoards == nil)
    }

    private func ask(_ board: WorkBoard?) {
        target = board
        name = board?.name ?? ""
        naming = true
    }

    private func row(_ board: WorkBoard) -> some View {
        let selected = board.id == model.workBoards?.selected?.id
        return Button {
            model.updateBoards { $0.selectedID = board.id }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.split.3x1")
                    .foregroundStyle(selected ? .white : Theme.secondaryText)
                Text(board.name).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(board.cards.filter { $0.archived == nil }.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(8)
            .background(selected ? Theme.cardBackgroundStrong : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            newBoardButton
            Divider()
            Button("Đổi tên…") { ask(board) }
            Button("Công việc đã lưu trữ…") { archiveOf = board }
            Divider()
            Button("Xóa bảng…", role: .destructive) {
                target = board
                deleting = true
            }
        }
    }
}

private struct WorkArchiveSheet: View {
    let model: ProjectsViewModel
    let boardID: UUID
    let close: () -> Void

    private var archived: [WorkCard] {
        (model.workBoards?.boards.first { $0.id == boardID }?.cards ?? [])
            .filter { $0.archived != nil }
            .sorted { ($0.archived ?? .distantPast) > ($1.archived ?? .distantPast) }
    }

    private func change(_ edit: (inout WorkBoard) -> Void) {
        model.updateBoards { data in
            if let i = data.boards.firstIndex(where: { $0.id == boardID }) { edit(&data.boards[i]) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Công việc đã lưu trữ").font(.headline)
            if archived.isEmpty {
                ProjectsEmptyState(
                    icon: "archivebox", title: "Chưa có gì được lưu trữ",
                    message: "Công việc lưu trữ từ bảng sẽ nằm ở đây để khôi phục."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(archived) { card in
                            HStack {
                                Text(card.displayTitle).lineLimit(1)
                                Spacer()
                                Button("Khôi phục") {
                                    var next = card
                                    next.archived = nil
                                    change { $0.upsert(next) }
                                }
                                Button("Xóa", role: .destructive) {
                                    change { $0.cards.removeAll { $0.id == card.id } }
                                }
                            }
                            .padding(8)
                            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Đóng", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 420)
    }
}
