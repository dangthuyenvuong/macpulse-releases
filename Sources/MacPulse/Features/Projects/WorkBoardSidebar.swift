import MacPulseCore
import SwiftUI

/// The boards of a project, in the left column.
struct WorkBoardSidebar: View {
    let model: ProjectsViewModel
    @State private var form: Form?
    @State private var target: WorkBoard?
    @State private var deleting = false
    @State private var archiveOf: WorkBoard?
    @State private var linking: Linking?
    @State private var unlinking: WorkBoard?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(model.workBoards?.boards ?? []) { row($0) }
            }
        }
        // The empty part below the list takes a right click too.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu {
            newBoardButton
            linkButton
        }
        .padding(.horizontal, 8)
        .safeAreaInset(edge: .bottom, spacing: 0) { syncStatus }
        .sheet(item: $linking) { target in
            BoardLinkForm { code, server in
                try await model.boardSync.link(code: code, server: server, project: target.id)
            } close: {
                linking = nil
            }
        }
        .alert(
            "Hủy liên kết bảng “\(unlinking?.name ?? "")”?",
            isPresented: Binding(get: { unlinking != nil }, set: { if !$0 { unlinking = nil } }),
            presenting: unlinking
        ) { board in
            Button("Đóng", role: .cancel) {}
            Button("Hủy liên kết", role: .destructive) {
                if let project = model.selectedProject?.id {
                    Task { await model.boardSync.unlink(board.id, project: project) }
                }
            }
        } message: { _ in
            Text("Công việc vẫn còn ở cả hai nơi nhưng không còn đồng bộ, và sẽ được đưa lên git trở lại.")
        }
        .sheet(item: $form) { form in
            WorkBoardForm(board: form.board) { name, instructions in
                model.updateBoards { data in
                    if let board = form.board {
                        if let i = data.boards.firstIndex(where: { $0.id == board.id }) {
                            data.boards[i].name = name
                            data.boards[i].instructions = instructions
                        }
                    } else {
                        data.add(name, instructions: instructions)
                    }
                }
            } close: {
                self.form = nil
            }
        }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.environment["MACPULSE_BOARD_SCREEN"] == "board" { form = Form(board: nil) }
            if ProcessInfo.processInfo.environment["MACPULSE_BOARD_SCREEN"] == "link" {
                linking = model.selectedProject.map { Linking(id: $0.id) }
            }
            #endif
        }
        .alert("Xóa bảng “\(target?.name ?? "")” và tất cả công việc?", isPresented: $deleting) {
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) {
                if let target {
                    model.updateBoards { $0.remove(target.id) }
                    model.boardSync.watch()
                }
            }
        } message: {
            if let target, model.boardSync.isLinked(target.id) {
                Text("Bảng đang liên kết: công việc trên space-erp vẫn được giữ nguyên.")
            }
        }
        .sheet(item: $archiveOf) { WorkArchiveSheet(model: model, boardID: $0.id) { archiveOf = nil } }
    }

    private var newBoardButton: some View {
        Button("Tạo bảng mới…") { form = Form(board: nil) }
            .disabled(model.workBoards == nil)
    }

    /// The project the link sheet adds a board to.
    private struct Linking: Identifiable {
        let id: UUID
    }

    private var linkButton: some View {
        Button("Liên kết bảng từ space-erp…") { linking = model.selectedProject.map { Linking(id: $0.id) } }
            .disabled(model.workBoards == nil)
    }

    /// How the selected board is doing, when it is linked.
    @ViewBuilder private var syncStatus: some View {
        if let board = model.workBoards?.selected, let status = model.boardSync.statuses[board.id] {
            VStack(alignment: .leading, spacing: 6) {
                Label(status.text, systemImage: status.icon)
                    .font(.system(size: 11))
                    .foregroundStyle(status.needsAttention ? Theme.red : Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if case .needsConsent = status {
                    Button("Bật đồng bộ") { model.boardSync.allow(board.id) }.controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    /// What the create and edit sheet is open for.
    private struct Form: Identifiable {
        let board: WorkBoard?
        var id: String { board?.id.uuidString ?? "new" }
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
                if let status = model.boardSync.statuses[board.id] {
                    Image(systemName: status.icon)
                        .font(.system(size: 10))
                        .foregroundStyle(status.needsAttention ? Theme.red : Theme.tertiaryText)
                        .accessibilityLabel(status.text)
                }
                Text("\(board.openCount)")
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
            linkButton
            if model.boardSync.isLinked(board.id) {
                Button("Đồng bộ ngay") { model.boardSync.poke(board.id) }
                Button("Hủy liên kết…") { unlinking = board }
            }
            Divider()
            Button("Chỉnh sửa bảng…") { form = Form(board: board) }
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
