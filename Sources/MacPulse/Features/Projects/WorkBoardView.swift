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

    @State private var naming: Naming?
    @State private var name = ""
    @State private var deletingColumn: WorkBoard.Column?
    @State private var deletingCard: WorkCard?
    @State private var hover: UUID?
    @State private var hoverCard: UUID?
    @State private var settingsColumn: UUID?
    /// The card under the pointer, which shows its menu button.
    @State private var pointedCard: UUID?

    /// The columns of a linked board are those of space-erp, edited there.
    private var locked: Bool { model.boardSync.isLinked(board.id) }

    @discardableResult
    private func change(_ edit: (inout WorkBoard) -> Void) -> Bool {
        let id = board.id
        return model.updateBoards { data in
            if let i = data.boards.firstIndex(where: { $0.id == id }) { edit(&data.boards[i]) }
        }
    }

    /// A task opens in a window of its own, so the board stays usable.
    private func open(_ card: WorkCard) {
        model.openCard(card, board: board.id)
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
        .alert(
            "Xóa công việc “\(deletingCard?.displayTitle ?? "")”?",
            isPresented: Binding(get: { deletingCard != nil }, set: { if !$0 { deletingCard = nil } }),
            presenting: deletingCard
        ) { card in
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) { change { $0.cards.removeAll { $0.id == card.id } } }
        }
    }

    private func applyDebugHooks() {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MACPULSE_BOARD_SCREEN"] {
        case "task": if let card = board.cards.first { open(card) }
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
            ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(board.columns) { column in
                        let items = board.ordered(shown, in: column)
                        let tint = column.color.flatMap { $0 == .gray ? nil : $0.swatch.opacity(0.1) }
                        lane(column, items: items)
                        .frame(width: BoardStyle.columnWidth, height: height)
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
                    if !locked { addColumnButton }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .onChange(of: model.flashingCard) { _, id in
                if let card = board.cards.first(where: { $0.id == id }) { scroller.scrollTo(card.columnID) }
            }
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
            return !locked && change { $0.moveColumn(id, onto: column.id) }
        }
        guard let id = UUID(uuidString: value), board.cards.contains(where: { $0.id == id }) else { return false }
        return change { $0.move(id, to: column.id, before: target) }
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

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(Color.black.opacity(0.25), in: Capsule())
    }

    private func lane(_ column: WorkBoard.Column, items: [WorkCard]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(column.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                countBadge(items.count)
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
            .onTapGesture(count: 2) { if !locked { ask(.column(column.id), current: column.name) } }
            .draggable("column:\(column.id.uuidString)") {
                Text(column.name).font(.system(size: 13, weight: .semibold))
                    .padding(10)
                    .frame(width: BoardStyle.columnWidth, alignment: .leading)
                    .background(Theme.sidebarBackground, in: RoundedRectangle(cornerRadius: 10))
            }
            .overlay {
                RightClickArea { settingsColumn = column.id }
            }

            if items.isEmpty {
                Text("Chưa có công việc")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { space in
                    ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(items) { card in
                                cardView(card, column: column)
                            }
                        }
                        .padding(8)
                        // The room below the last card takes the double click too.
                        .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .top)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { open(WorkCard(columnID: column.id)) }
                    }
                    // A closed task may sit out of sight, such as after a change of column.
                    .onChange(of: model.flashingCard, initial: true) { _, id in
                        if let id, items.contains(where: { $0.id == id }) { scroller.scrollTo(id) }
                    }
                    }
                }
            }

            footer(column)
        }
        // Without it an empty column has nothing to click on.
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(WorkCard(columnID: column.id)) }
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
            locked: locked,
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
        Button { open(WorkCard(columnID: column.id)) } label: {
            Label("Thêm công việc", systemImage: "plus")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryText)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(8)
    }

    // Not a button: a button takes the drag for itself.
    private func cardView(_ card: WorkCard, column: WorkBoard.Column) -> some View {
        WorkCardTile(
            card: card, chats: model.selectedProject.map { model.chatSigns(ofTask: card.id, in: $0.id) } ?? [],
            lit: model.flashingCard == card.id && model.flashLit,
            isOpen: model.openedCard == card.id
        )
            .overlay(alignment: .top) {
                if hoverCard == card.id {
                    Capsule().fill(BoardStyle.accent).frame(height: 2).offset(y: -5)
                }
            }
            .onTapGesture { open(card) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(card) }
            .draggable(card.id.uuidString) {
                WorkCardTile(card: card)
                    .frame(width: BoardStyle.columnWidth - 16)
            }
            .dropDestination(for: String.self) { values, _ in
                drop(values, on: column, before: card.id)
            } isTargeted: { active in
                if active { hoverCard = card.id } else if hoverCard == card.id { hoverCard = nil }
            }
            .accessibilityAction(named: "Mở menu") { showMenu(card, column: column) }
            .overlay { RightClickArea { showMenu(card, column: column) } }
            .overlay(alignment: .topTrailing) {
                if pointedCard == card.id {
                    IconButton(title: "Tùy chọn công việc", icon: "ellipsis", iconSize: 12) {
                        showMenu(card, column: column)
                    }
                    .padding(6)
                }
            }
            // Over the button too, so it does not go when the pointer reaches it.
            .onHover { inside in
                if inside { pointedCard = card.id } else if pointedCard == card.id { pointedCard = nil }
            }
    }

    private func showMenu(_ card: WorkCard, column: WorkBoard.Column) {
        let targets = board.columns.filter { $0.id != column.id }.map { target in
            WorkCardMenu.Entry.action(target.name) { _ = drop([card.id.uuidString], on: target) }
        }
        let entries: [WorkCardMenu.Entry] = [
            .action("Mở") { open(card) },
            .action(card.pinned == true ? "Bỏ ghim" : "Ghim lên đầu") {
                update(card) { $0.pinned = $0.pinned != true }
            },
            .submenu("Chuyển tới cột", targets),
            .action("Nhân bản") { update(card.copy(to: column.id)) { _ in } },
            .divider,
            .action("Lưu trữ") { update(card) { $0.archived = Date() } },
            .action("Xóa…") { deletingCard = card },
        ]
        // Later: the menu holds the run loop, and this may be inside an event monitor.
        DispatchQueue.main.async { WorkCardMenu.popUp(entries) }
    }

    private func update(_ card: WorkCard, _ body: (inout WorkCard) -> Void) {
        var next = card
        body(&next)
        change { $0.upsert(next) }
    }

}

struct WorkCardTile: View {
    let card: WorkCard
    var chats: [TaskChatSign] = []
    var lit = false
    /// Its window is open.
    var isOpen = false
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                if card.pinned == true {
                    Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.secondaryText)
                }
                if card.percent == 100 {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.green)
                        .accessibilityLabel("Đã hoàn thành")
                }
                Text(card.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(3)
            }
            // Room for the menu button shown on hover.
            .padding(.trailing, 20)
            if card.percent > 0 && card.percent < 100 {
                ProgressView(value: Double(card.percent), total: 100)
                    .progressViewStyle(.linear).controlSize(.mini).tint(BoardStyle.accent)
            }
            HStack(spacing: 8) {
                if card.priority != .normal {
                    Label(card.priority.title, systemImage: "flag.fill").foregroundStyle(card.priority.color)
                }
                if card.todos.total > 0 {
                    Label("\(card.todos.done)/\(card.todos.total)", systemImage: "checklist")
                }
                Spacer(minLength: 0)
                ForEach(chats) { TaskChatMark(app: $0.app, state: $0.state) }
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(isHovered ? 0.12 : 0.075), in: RoundedRectangle(cornerRadius: 8))
        .background(BoardStyle.accent.opacity(lit ? 0.22 : 0), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(BoardStyle.accent.opacity(lit ? 1 : 0), lineWidth: 2) }
        .animation(.easeInOut(duration: 0.2), value: lit)
        .overlay { if isOpen { RunningBorder(cornerRadius: 8) } }
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

/// A blue light that runs around the edge. It stands still when motion is reduced.
/// It moves by distance along the edge, not by angle: an angular gradient on a wide card
/// stretches the tail on the long sides and flashes it past the short ones.
private struct RunningBorder: View {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { context in
            let head = context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 2.4) / 2.4
            Canvas { graphics, size in
                // Inset by half the line, so the stroke stays inside the card.
                let edge = Path(
                    roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1),
                    cornerRadius: cornerRadius - 1
                )
                graphics.stroke(edge, with: .color(Theme.selection.opacity(reduceMotion ? 1 : 0.4)), lineWidth: 2)
                guard !reduceMotion else { return }
                // Layers of growing length that all end at the head add up to a smooth fade.
                func light(_ color: Color, length: Double, layers: Int) {
                    for layer in 1...layers {
                        let start = head - length * Double(layer) / Double(layers)
                        var part = edge.trimmedPath(from: max(start, 0), to: head)
                        // The rest of a tail that reaches back over the start of the path.
                        if start < 0 { part.addPath(edge.trimmedPath(from: 1 + start, to: 1)) }
                        graphics.stroke(part, with: .color(color), lineWidth: 2)
                    }
                }
                light(Theme.iconBlue.opacity(0.16), length: 0.3, layers: 20)
                light(Color.white.opacity(0.2), length: 0.06, layers: 6)
            }
        }
        .allowsHitTesting(false)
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
