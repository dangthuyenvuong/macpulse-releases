import MacPulseCore
import SwiftUI

extension WorkCard.Priority {
    var title: String {
        switch self {
        case .low: "Thấp"
        case .normal: "Bình thường"
        case .high: "Cao"
        case .urgent: "Khẩn cấp"
        }
    }

    var color: Color {
        switch self {
        case .low: .mint
        case .normal: .blue
        case .high: .orange
        case .urgent: .red
        }
    }
}

extension FormatStyle where Self == Date.FormatStyle {
    static var vietnamese: Date.FormatStyle { Date.FormatStyle(locale: Locale(identifier: "vi_VN")) }
}

enum BoardStyle {
    static let accent = Color(red: 0.94, green: 0.06, blue: 0.18)
    static let column = Color.white.opacity(0.033)
    static let pill = Color.white.opacity(0.055)
    static let columnWidth: CGFloat = 288
}

extension WorkBoard.Column.Color {
    var title: String {
        switch self {
        case .green: "Xanh lá"
        case .yellow: "Vàng"
        case .orange: "Cam"
        case .red: "Đỏ"
        case .purple: "Tím"
        case .blue: "Xanh dương"
        case .teal: "Xanh ngọc"
        case .lime: "Xanh chanh"
        case .fuchsia: "Hồng tím"
        case .gray: "Xám"
        }
    }

    var swatch: Color {
        switch self {
        case .green: Color(red: 0.13, green: 0.77, blue: 0.37)
        case .yellow: Color(red: 0.92, green: 0.70, blue: 0.03)
        case .orange: Color(red: 0.98, green: 0.45, blue: 0.09)
        case .red: Color(red: 0.94, green: 0.27, blue: 0.27)
        case .purple: Color(red: 0.66, green: 0.33, blue: 0.97)
        case .blue: Color(red: 0.23, green: 0.51, blue: 0.96)
        case .teal: Color(red: 0.08, green: 0.72, blue: 0.65)
        case .lime: Color(red: 0.52, green: 0.80, blue: 0.09)
        case .fuchsia: Color(red: 0.85, green: 0.27, blue: 0.94)
        case .gray: Color(red: 0.63, green: 0.63, blue: 0.67)
        }
    }
}

extension WorkCard {
    var deadlineColor: Color? {
        switch deadlineStatus() {
        case .overdue: Color(red: 0.96, green: 0.25, blue: 0.37)
        case .today: Color(red: 0.98, green: 0.45, blue: 0.09)
        case .soon: Color(red: 0.96, green: 0.62, blue: 0.04)
        case nil: nil
        }
    }

    var displayTitle: String { title.isEmpty ? "Công việc chưa đặt tên" : title }
}

struct WorkBoardView: View {
    let model: ProjectsViewModel
    let board: WorkBoard

    /// What the name alert is editing.
    private enum Naming: Equatable {
        case newColumn, column(UUID)

        var title: String {
            switch self {
            case .newColumn: "Thêm cột"
            case .column: "Đổi tên cột"
            }
        }
    }

    @State private var draft: WorkCard?
    @State private var naming: Naming?
    @State private var name = ""
    @State private var deletingColumn: WorkBoard.Column?
    @State private var hover: UUID?
    @State private var hoverCard: UUID?
    @State private var settingsColumn: UUID?
    @State private var blocked: WorkBoard.MoveBlock?

    @discardableResult
    private func change(_ edit: (inout WorkBoard) -> Void) -> Bool {
        let id = board.id
        return model.updateBoards { data in
            if let i = data.boards.firstIndex(where: { $0.id == id }) { edit(&data.boards[i]) }
        }
    }

    private func ask(_ target: Naming, current: String = "") {
        name = current
        naming = target
    }

    var body: some View {
        VStack(spacing: 0) {
            kanban
        }
        .onAppear { applyDebugHooks() }
        .sheet(item: $draft) { item in
            WorkCardEditor(card: item, board: board, change: { change($0) }) { draft = nil }
        }
        .alert(
            "Không chuyển được công việc",
            isPresented: Binding(get: { blocked != nil }, set: { if !$0 { blocked = nil } }),
            presenting: blocked
        ) { _ in
            Button("Đã hiểu", role: .cancel) {}
        } message: { block in
            Text(block.message)
        }
        // Columns that archive on a schedule catch up while the board is open.
        .task(id: board.id) {
            while !Task.isCancelled {
                var copy = board
                if copy.runAutoArchive() { change { $0.runAutoArchive() } }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .alert(
            naming?.title ?? "",
            isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }),
            presenting: naming
        ) { target in
            TextField("Tên", text: $name)
            Button("Hủy", role: .cancel) {}
            Button("Lưu") { save(target) }
        }
        .alert(
            "Xóa cột “\(deletingColumn?.name ?? "")” và các công việc trong cột?",
            isPresented: Binding(get: { deletingColumn != nil }, set: { if !$0 { deletingColumn = nil } }),
            presenting: deletingColumn
        ) { column in
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) { change { $0.removeColumn(column.id) } }
        }
    }

    private func applyDebugHooks() {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MACPULSE_BOARD_SCREEN"] {
        case "task": draft = board.cards.first
        case "settings":
            Task {
                try? await Task.sleep(for: .seconds(1))
                settingsColumn = board.columns.first?.id
            }
        default: break
        }
        #endif
    }

    private func save(_ target: Naming) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        switch target {
        case .newColumn:
            change { $0.columns.append(.init(value)) }
        case .column(let id):
            change { board in
                if let i = board.columns.firstIndex(where: { $0.id == id }) { board.columns[i].name = value }
            }
        }
    }

    // MARK: - Columns

    private var kanban: some View {
        GeometryReader { proxy in
            let shown = board.cards
            let height = max(0, proxy.size.height - 16)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(board.columns) { column in
                        let items = board.ordered(shown, in: column)
                        let tint = column.color.flatMap { $0 == .gray ? nil : $0.swatch.opacity(0.1) }
                        Group {
                            if column.collapsed == true {
                                collapsedLane(column, count: items.count)
                            } else {
                                lane(column, items: items).frame(width: BoardStyle.columnWidth, height: height)
                            }
                        }
                        .background(tint ?? BoardStyle.column, in: RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            if hover == column.id {
                                RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.28))
                            }
                        }
                        .dropDestination(for: String.self) { values, _ in
                            drop(values, on: column)
                        } isTargeted: { active in
                            if active { hover = column.id } else if hover == column.id { hover = nil }
                        }
                    }
                    addColumnButton
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }

    /// Dragged cards carry their id; columns carry it behind "column:".
    private func drop(_ values: [String], on column: WorkBoard.Column, before target: UUID? = nil) -> Bool {
        hover = nil
        hoverCard = nil
        guard let value = values.first else { return false }
        if value.hasPrefix("column:") {
            guard let id = UUID(uuidString: String(value.dropFirst(7))) else { return false }
            return change { $0.moveColumn(id, onto: column.id) }
        }
        guard let id = UUID(uuidString: value), board.cards.contains(where: { $0.id == id }) else { return false }
        var block: WorkBoard.MoveBlock?
        let saved = change { block = $0.move(id, to: column.id, before: target) }
        blocked = block
        return saved && block == nil
    }

    private var addColumnButton: some View {
        Button { ask(.newColumn) } label: {
            Label("Thêm cột", systemImage: "plus")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 14)
                .frame(width: BoardStyle.columnWidth, height: 40, alignment: .leading)
                .background(BoardStyle.column, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func setCollapsed(_ id: UUID, _ value: Bool) {
        change { board in
            if let i = board.columns.firstIndex(where: { $0.id == id }) { board.columns[i].collapsed = value }
        }
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(Color.black.opacity(0.25), in: Capsule())
    }

    private func collapsedLane(_ column: WorkBoard.Column, count: Int) -> some View {
        Button { setCollapsed(column.id, false) } label: {
            VStack(spacing: 12) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                countBadge(count)
                Text(column.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .rotationEffect(.degrees(90))
                    .frame(width: 20, height: 160)
            }
            .padding(.vertical, 12)
            .frame(width: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable("column:\(column.id.uuidString)")
        .tooltip("Mở rộng cột")
    }

    private func lane(_ column: WorkBoard.Column, items: [WorkCard]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(column.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                countBadge(items.count)
                IconButton(title: "Thu gọn cột", icon: "chevron.left.forwardslash.chevron.right", iconSize: 10) {
                    setCollapsed(column.id, true)
                }
                IconButton(
                    title: "Cài đặt cột", icon: "ellipsis", iconSize: 12,
                    isActive: settingsColumn == column.id
                ) { settingsColumn = column.id }
                .rotationEffect(.degrees(90))
                .popover(isPresented: Binding(
                    get: { settingsColumn == column.id },
                    set: { if !$0, settingsColumn == column.id { settingsColumn = nil } }
                ), arrowEdge: .bottom) { columnSettings(column) }
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(height: 40)
            .contentShape(Rectangle())
            .draggable("column:\(column.id.uuidString)") {
                Text(column.name).font(.system(size: 13, weight: .semibold))
                    .padding(10)
                    .frame(width: BoardStyle.columnWidth, alignment: .leading)
                    .background(Theme.sidebarBackground, in: RoundedRectangle(cornerRadius: 10))
            }
            .contextMenu { columnActions(column) }

            if items.isEmpty {
                Text("Chưa có công việc")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { card in
                            cardView(card, column: column)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: .infinity)
            }

            footer(column)
        }
        .onTapGesture(count: 2) { draft = WorkCard(columnID: column.id) }
    }

    @ViewBuilder
    private func columnActions(_ column: WorkBoard.Column) -> some View {
        Button("Thêm công việc") { draft = WorkCard(columnID: column.id) }
        Button("Đổi tên cột…") { ask(.column(column.id), current: column.name) }
        Button("Cài đặt cột…") { settingsColumn = column.id }
        Divider()
        Button("Chuyển sang trái") { change { $0.shiftColumn(column.id, by: -1) } }
            .disabled(board.columns.first?.id == column.id)
        Button("Chuyển sang phải") { change { $0.shiftColumn(column.id, by: 1) } }
            .disabled(board.columns.last?.id == column.id)
        Divider()
        Button("Xóa cột…", role: .destructive) { deletingColumn = column }
            .disabled(board.columns.count < 2)
    }

    private func edit(_ id: UUID, _ body: (inout WorkBoard.Column) -> Void) {
        change { board in
            if let i = board.columns.firstIndex(where: { $0.id == id }) { body(&board.columns[i]) }
        }
    }

    private func columnSettings(_ column: WorkBoard.Column) -> some View {
        WorkColumnSettings(
            column: column,
            canDelete: board.columns.count > 1,
            edit: { body in edit(column.id, body) },
            onRename: {
                settingsColumn = nil
                ask(.column(column.id), current: column.name)
            },
            onArchiveAll: {
                settingsColumn = nil
                change { $0.archiveCards(in: column.id) }
            },
            onDelete: {
                settingsColumn = nil
                deletingColumn = column
            }
        )
    }

    private func footer(_ column: WorkBoard.Column) -> some View {
        let templates = board.templates ?? []
        return HStack(spacing: 4) {
            Button { draft = WorkCard(columnID: column.id) } label: {
                Label("Thêm công việc", systemImage: "plus")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            BoardMenu(title: "Tạo từ mẫu", icon: "rectangle.3.group") {
                if templates.isEmpty {
                    Text("Chưa có mẫu. Chuột phải một công việc để lưu làm mẫu.")
                } else {
                    ForEach(templates) { template in
                        Button(template.title) { draft = template.copy(to: column.id) }
                    }
                    Divider()
                    Menu("Xóa mẫu") {
                        ForEach(templates) { template in
                            Button(template.title, role: .destructive) {
                                change { $0.templates?.removeAll { $0.id == template.id } }
                            }
                        }
                    }
                }
            }
        }
        .padding(8)
    }

    // Not a button: a button takes the drag for itself.
    private func cardView(_ card: WorkCard, column: WorkBoard.Column) -> some View {
        WorkCardTile(card: card, hidesDeadline: column.hideDeadline == true)
            .overlay(alignment: .top) {
                if hoverCard == card.id {
                    Capsule().fill(BoardStyle.accent).frame(height: 2).offset(y: -5)
                }
            }
            .onTapGesture { draft = card }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { draft = card }
            .draggable(card.id.uuidString) {
                WorkCardTile(card: card, hidesDeadline: false)
                    .frame(width: BoardStyle.columnWidth - 16)
            }
            .dropDestination(for: String.self) { values, _ in
                drop(values, on: column, before: card.id)
            } isTargeted: { active in
                if active { hoverCard = card.id } else if hoverCard == card.id { hoverCard = nil }
            }
            .contextMenu {
                Button("Mở") { draft = card }
                Button(card.pinned == true ? "Bỏ ghim" : "Ghim lên đầu") {
                    update(card) { $0.pinned = $0.pinned != true }
                }
                Menu("Chuyển tới cột") {
                    ForEach(board.columns.filter { $0.id != column.id }) { target in
                        Button(target.name) { _ = drop([card.id.uuidString], on: target) }
                    }
                }
                Button("Nhân bản") { update(card.copy(to: column.id)) { _ in } }
                Button("Lưu làm mẫu") {
                    change { $0.templates = ($0.templates ?? []) + [card.copy(to: card.columnID)] }
                }
                Divider()
                Button("Lưu trữ") { update(card) { $0.archived = Date() } }
            }
    }

    private func update(_ card: WorkCard, _ body: (inout WorkCard) -> Void) {
        var next = card
        body(&next)
        change { $0.upsert(next) }
    }

}

extension WorkBoard.MoveBlock {
    var message: String {
        switch self {
        case .unfinishedChecklist: "Cột này yêu cầu hoàn thành hết việc con trước khi chuyển vào."
        case .assigneeBusy(let name): "“\(name)” đã có một công việc trong cột này."
        }
    }
}

struct WorkCardTile: View {
    let card: WorkCard
    let hidesDeadline: Bool
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                if card.pinned == true {
                    Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.secondaryText)
                }
                Text(card.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(3)
                    .strikethrough(card.percent == 100, color: Theme.tertiaryText)
            }
            if card.percent > 0 && card.percent < 100 {
                ProgressView(value: Double(card.percent), total: 100)
                    .progressViewStyle(.linear).controlSize(.mini).tint(BoardStyle.accent)
            }
            HStack(spacing: 8) {
                if card.priority != .normal {
                    Label(card.priority.title, systemImage: "flag.fill").foregroundStyle(card.priority.color)
                }
                if let list = card.checklist, !list.isEmpty {
                    Label("\(list.filter(\.done).count)/\(list.count)", systemImage: "checklist")
                }
                if let count = card.comments?.count, count > 0 {
                    Label("\(count)", systemImage: "bubble.left")
                }
                if card.isTiming { Image(systemName: "timer").foregroundStyle(BoardStyle.accent) }
                Spacer(minLength: 0)
                if let due = card.due, !hidesDeadline {
                    Label(due.formatted(.vietnamese.day(.twoDigits).month(.twoDigits)), systemImage: "calendar")
                        .foregroundStyle(card.percent == 100 ? Theme.secondaryText : card.deadlineColor ?? Theme.secondaryText)
                }
                if !card.assignee.isEmpty { WorkAvatar(name: card.assignee) }
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(isHovered ? 0.12 : 0.075), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

struct WorkAvatar: View {
    let name: String
    var side: CGFloat = 18

    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: side * 0.55, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(BoardStyle.accent.opacity(0.75), in: Circle())
            .accessibilityLabel(name)
    }
}

/// A menu that looks like `IconButton`: flat at rest, a gray square on hover.
struct BoardMenu<Items: View>: View {
    let title: String
    var icon: String?
    @ViewBuilder let items: Items
    @State private var isHovered = false

    var body: some View {
        Menu {
            items
        } label: {
            Group {
                if let icon {
                    Image(systemName: icon)
                } else {
                    Image(systemName: "ellipsis").rotationEffect(.degrees(90))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.secondaryText)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .background(isHovered ? Theme.cardBackgroundStrong : .clear, in: RoundedRectangle(cornerRadius: 6))
        .onHover { isHovered = $0 }
        .tooltip(title)
        .accessibilityLabel(title)
    }
}
