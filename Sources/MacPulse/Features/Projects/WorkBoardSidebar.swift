import MacPulseCore
import SwiftUI

/// The boards of a project, in the left column.
struct WorkBoardSidebar: View {
    let model: ProjectsViewModel
    @State private var form: Form?
    @State private var target: WorkBoard?
    @State private var deleting = false
    @State private var archiveOf: WorkBoard?
    @State private var addingPlan = false
    @State private var planName = ""

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(model.workBoards?.boards ?? []) { row($0) }
                planSection
                TeamSidebarRow(model: model)
            }
        }
        // The empty part below the list takes a right click too.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu {
            newBoardButton
        }
        .padding(.horizontal, 8)
        .safeAreaInset(edge: .bottom, spacing: 0) { syncStatus }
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
            #endif
        }
        .alert("Xóa bảng “\(target?.name ?? "")” và tất cả công việc?", isPresented: $deleting) {
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) {
                if let target { model.deleteBoard(target.id) }
            }
        } message: {
            if let target, let project = model.selectedProject,
               model.boardStore(of: project.id)?.syncProjectKey(board: target.id) != nil {
                Text("Bảng này cũng sẽ bị xóa trên máy chủ và các máy đang đồng bộ dự án.")
            }
        }
        #if DEBUG
        .task(id: model.planDocuments.isEmpty) {
            if let file = ProcessInfo.processInfo.environment["MACPULSE_PLAN_OPEN"], model.planDocumentPath == nil,
               let document = model.planDocuments.first(where: { $0.id == file }) {
                model.openPlan(document)
            }
        }
        #endif
        .sheet(item: $archiveOf) { WorkArchiveSheet(model: model, boardID: $0.id) { archiveOf = nil } }
    }

    @ViewBuilder private var planSection: some View {
        if !model.planDocuments.isEmpty {
            HStack {
                Text("Kế hoạch")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                IconButton(title: "Thêm tài liệu kế hoạch", icon: "plus") {
                    planName = ""
                    addingPlan = true
                }
            }
            .padding(.leading, 8)
            .padding(.top, 14)
            .alert("Tài liệu kế hoạch mới", isPresented: $addingPlan) {
                TextField("Tên", text: $planName)
                Button("Hủy", role: .cancel) {}
                Button("Tạo") { model.addPlan(named: planName) }
            }
            ForEach(model.planDocuments) { planRow($0) }
        }
    }

    private func planRow(_ document: PlanDocuments.Document) -> some View {
        let selected = document.url.path == model.planDocumentPath
        return Button {
            model.openPlan(document)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .foregroundStyle(selected ? .white : Theme.secondaryText)
                Text(document.title).lineLimit(1)
                    .foregroundStyle(document.exists ? .primary : Theme.secondaryText)
                Spacer(minLength: 4)
                if model.isDirty(document.url.path) {
                    Circle().fill(Theme.secondaryText).frame(width: 7, height: 7)
                        .accessibilityLabel("Chưa lưu")
                }
            }
            .padding(8)
            .background(selected ? Theme.cardBackgroundStrong : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if document.exists {
                Button("Chuyển vào Thùng rác", role: .destructive) { model.trashPlan(document) }
            }
        }
    }

    private var newBoardButton: some View {
        Button("Tạo bảng mới…") { form = Form(board: nil) }
            .disabled(model.workBoards == nil)
    }

    /// How the selected board is doing, when it is linked.
    @ViewBuilder private var syncStatus: some View {
        if let project = model.selectedProject,
           let status = model.workBoards?.selected.flatMap({ model.boardSync.statuses[$0.id] })
                ?? model.boardSync.projectStatuses[project.id] {
            VStack(alignment: .leading, spacing: 6) {
                Label(status.text, systemImage: status.icon)
                    .font(.system(size: 11))
                    .foregroundStyle(status.needsAttention ? Theme.red : Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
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
        let selected = board.id == model.workBoards?.selected?.id && model.planDocumentPath == nil
        return Button {
            model.closePlan()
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
            if let project = model.selectedProject, model.boardSync.statuses[board.id] != nil {
                Button("Đồng bộ ngay") { model.boardSync.poke(project: project.id, boards: [board.id]) }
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
