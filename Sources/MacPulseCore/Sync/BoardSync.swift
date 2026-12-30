import Foundation

/// One pass that brings a local board and the sync server together.
///
/// Three sides are compared: the card here, what both last agreed on (`SyncState`)
/// and the card on the server. A field changed on one side follows it. When both
/// wrote different text, the server's stays in the card and the one from here is
/// kept in a second card, so nothing is lost. A card is only removed here because
/// the server no longer has it, and only there because it was deleted in the app
/// (`deleted.json`): a file that merely disappeared is brought back.
@MainActor
public struct BoardSync {
    public struct Outcome: Equatable, Sendable {
        /// Files here were changed.
        public var changedLocally = false
        /// The server takes column changes from here.
        public var editableColumns = false
        /// A concurrent write or a newly created conflict copy needs another pass.
        public var needsFollowUp = false
        /// Things that could not be sent, to show the user.
        public var problems: [String] = []
    }

    public static let conflictSuffix = " (bản xung đột)"
    /// space-erp's limit.
    static let columnTitleLimit = 120

    let store: WorkBoardStore
    let board: UUID
    let server: any SyncServer
    let link: BoardLink

    public init(store: WorkBoardStore, board: UUID, link: BoardLink, server: any SyncServer) {
        self.store = store
        self.board = board
        self.link = link
        self.server = server
    }

    /// A card as it was read, and as it should become. Applied only while it is
    /// still as read, so typing done during a request is never overwritten.
    private struct Change {
        var id: UUID
        var before: WorkCard?
        var after: WorkCard?
        /// For a pulled change, remembered only once it is really here.
        var base: SyncState.Card?
    }

    private func loadBoard() throws -> WorkBoard {
        guard let found = try store.load()?.boards.first(where: { $0.id == board }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return found
    }

    public func run() async throws -> Outcome {
        try await run(snapshot: server.snapshot())
    }

    public func run(snapshot: SyncSnapshot) async throws -> Outcome {
        var snapshot = snapshot
        // Read after the request: nothing below may be older than the answer.
        var outcome = Outcome()
        var state = store.syncState(board: board, link: link)
        let deleted = store.deletedCards(board: board)
        var local = try loadBoard()
        outcome.editableColumns = snapshot.editableColumns == true
        var dropping: Set<String> = []
        if outcome.editableColumns {
            dropping = try await pushColumns(&snapshot, local: local, state: state)
        }
        // A column removed here stays away until the server has answered.
        var shown = snapshot
        shown.columns.removeAll { dropping.contains($0.id) }
        let columnsApplied = try applyColumns(shown, to: &local)
        outcome.changedLocally = columnsApplied.changed

        let columns = Dictionary(snapshot.columns.map { (SyncID.local($0.id), $0.id) }) { first, _ in first }
        let remote = Dictionary(snapshot.tasks.map { (SyncID.local($0.id), $0) }) { first, _ in first }
        let cards = Dictionary(local.cards.map { ($0.id, $0) }) { first, _ in first }
        let known = Set(state.cards.keys.compactMap(UUID.init))
        var changes: [Change] = []
        var forgotten: Set<UUID> = []

        func fields(_ card: WorkCard, base: SyncState.Card?) -> SyncFields {
            Self.fields(of: card, column: columns[card.columnID] ?? base?.fields.columnId ?? snapshot.columns.first?.id ?? "", native: link.projectKey != nil)
        }

        // Server order first, so new cards arrive in it.
        var ids = snapshot.tasks.map { SyncID.local($0.id) }
        ids += local.cards.map(\.id).filter { remote[$0] == nil }
        ids += known.union(deleted).filter { remote[$0] == nil && cards[$0] == nil }

        for id in ids {
            let base = state.cards[id.uuidString]
            let card = cards[id]
            let task = remote[id]
            // Nothing is put back into a column removed here. If the server
            // still has a card in it, the column returns and the card with it.
            if let task, dropping.contains(task.columnId), !deleted.contains(id) || base?.version != task.version,
               card == nil || base?.fields.columnId != task.columnId {
                continue
            }
            do {
                switch (task, card) {
                case (let task?, nil):
                    if deleted.contains(id) {
                        // Changed on the server since it was deleted here: it comes back.
                        if let base, base.version == task.version {
                            try await server.delete(task.id, baseVersion: base.version)
                            state.cards[id.uuidString] = nil
                            forgotten.insert(id)
                            continue
                        }
                        forgotten.insert(id)
                    }
                    changes.append(pull(task, into: nil, id: id))

                case (let task?, let card?):
                    // Back after a delete (git, an undo): no longer deleted.
                    if deleted.contains(id) { forgotten.insert(id) }
                    let mine = fields(card, base: base)
                    if mine == task.fields {
                        state.cards[id.uuidString] = .init(serverID: task.id, version: task.version, fields: mine)
                    } else if let base, mine == base.fields {
                        if base.version != task.version { changes.append(pull(task, into: card, id: id)) }
                    } else if let base, base.version == task.version {
                        try await push(card, fields: mine, serverID: task.id, baseVersion: task.version, state: &state, changes: &changes)
                    } else {
                        let (merged, lost) = Self.merge(mine: mine, theirs: task.fields, base: base?.fields)
                        if merged == task.fields {
                            changes.append(pull(task, into: card, id: id))
                        } else {
                            try await push(card, fields: merged, serverID: task.id, baseVersion: task.version, state: &state, changes: &changes)
                        }
                        // Only once the merge went through, or a retry would copy again.
                        if let lost {
                            var copy = card.copy(to: card.columnID)
                            let room = 200 - Self.conflictSuffix.count
                            copy.title = String(lost.title.prefix(room)) + Self.conflictSuffix
                            copy.notes = lost.markdown
                            copy.checklist = lost.checklist
                            copy.progress = lost.progress
                            changes.append(Change(id: copy.id, before: nil, after: copy))
                            outcome.needsFollowUp = true
                        }
                    }

                case (nil, let card?):
                    if let base, fields(card, base: base) == base.fields {
                        changes.append(Change(id: id, before: card, after: nil))
                        state.cards[id.uuidString] = nil
                    } else if !card.isBlank {
                        // New here, or edited after someone deleted it there.
                        try await push(
                            card, fields: fields(card, base: base), serverID: base?.serverID ?? id.uuidString.lowercased(),
                            baseVersion: nil, state: &state, changes: &changes
                        )
                    }

                case (nil, nil):
                    state.cards[id.uuidString] = nil
                    forgotten.insert(id)
                }
            } catch SyncError.conflict, SyncError.gone {
                outcome.needsFollowUp = true
            } catch SyncError.rejected(let message) {
                let title = card?.title ?? task?.title ?? ""
                outcome.problems.append("\(title): \(message)")
            }
        }

        // Pictures are fetched before the text that shows them.
        for change in changes {
            for name in Self.images(in: change.after?.notes ?? "") where store.imageURL("images/\(name)", board: board) == nil {
                do {
                    try store.writeImage(try await server.download(name), name: name, board: board)
                    state.uploadedImages.insert(name)
                } catch SyncError.notFound {}
            }
        }

        if try apply(changes, state: &state) { outcome.changedLocally = true }

        // Removed once the cards moved out of them or deleted with them are sent.
        var kept = false
        for column in snapshot.columns where dropping.contains(column.id) {
            do {
                try await server.deleteColumn(column.id)
                snapshot.columns.removeAll { $0.id == column.id }
                shown.columns.removeAll { $0.id == column.id }
            } catch SyncError.conflict {
                outcome.problems.append("Cột “\(column.title)” còn công việc trên máy chủ nên được giữ lại")
                kept = true
            }
        }
        var columnsAgreed = columnsApplied.agreed
        if kept {
            local = try loadBoard()
            let restored = try applyColumns(snapshot, to: &local)
            outcome.changedLocally = outcome.changedLocally || restored.changed
            columnsAgreed = columnsAgreed && restored.agreed
            shown = snapshot
        }
        if !outcome.editableColumns {
            state.columns = nil
        } else if columnsAgreed {
            state.columns = shown.columns.map { .init(id: $0.id, title: $0.title) }
        }

        if try await syncOrder(shown, state: &state) { outcome.changedLocally = true }
        try store.saveSyncState(state, board: board)
        try store.clearDeleted(forgotten, board: board)
        return outcome
    }

    // MARK: - Columns

    /// Sends what changed here since both sides last agreed, and returns the
    /// columns removed here: those are deleted after their cards are sent.
    /// What the web changed too stays as the web has it.
    private func pushColumns(_ snapshot: inout SyncSnapshot, local: WorkBoard, state: SyncState) async throws -> Set<String> {
        // Never agreed, as just after linking: the server's columns are taken.
        guard let base = state.columns else { return [] }
        let agreed = Dictionary(base.map { (SyncID.local($0.id), $0.title) }) { first, _ in first }
        var created: [String] = []

        for column in local.columns {
            let title = String(column.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.columnTitleLimit))
            guard !title.isEmpty else { continue }
            if let i = snapshot.columns.firstIndex(where: { SyncID.local($0.id) == column.id }) {
                let theirs = snapshot.columns[i]
                guard let before = agreed[column.id], title != before, theirs.title == before else { continue }
                do {
                    try await server.putColumn(theirs.id, title: title, create: false)
                    snapshot.columns[i].title = title
                } catch SyncError.gone {}
            } else if agreed[column.id] == nil {
                let id = column.id.uuidString.lowercased()
                try await server.putColumn(id, title: title, create: true)
                snapshot.columns.append(.init(id: id, title: title))
                created.append(id)
            }
        }

        let kept = Set(local.columns.map(\.id))
        let dropping = Set(snapshot.columns.filter { agreed[SyncID.local($0.id)] != nil && !kept.contains(SyncID.local($0.id)) }.map(\.id))

        // Order, among the columns both sides have.
        let ids = Dictionary(snapshot.columns.map { (SyncID.local($0.id), $0.id) }) { first, _ in first }
        let mine = local.columns.compactMap { ids[$0.id] }
        let theirs = snapshot.columns.map(\.id)
        // The server put the new ones at the end.
        let before = base.map(\.id) + created
        let shared = Set(mine).intersection(theirs).intersection(before)
        let old = before.filter(shared.contains)
        if mine.filter(shared.contains) != old, theirs.filter(shared.contains) == old {
            try await server.orderColumns(mine)
            let rank = Dictionary(mine.enumerated().map { ($1, $0) }) { first, _ in first }
            snapshot.columns = snapshot.columns.enumerated().sorted {
                (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset)
            }.map(\.element)
        }
        return dropping
    }

    /// Makes the columns here those of the server; colors chosen here stay.
    /// Nothing is written over a change made while the server was answering:
    /// `agreed` is false then, and the next pass sends it.
    private func applyColumns(_ snapshot: SyncSnapshot, to local: inout WorkBoard) throws -> (changed: Bool, agreed: Bool) {
        guard !snapshot.columns.isEmpty else { return (false, false) }
        let columns = snapshot.columns.map { column in
            let id = SyncID.local(column.id)
            var next = WorkBoard.Column(id: id, name: column.title)
            next.color = local.columns.first { $0.id == id }?.color
            next.autoCompleteOnMove = column.autoComplete ? true : nil
            return next
        }
        guard columns != local.columns || (link.projectKey == nil && local.name != snapshot.board.name) else { return (false, true) }
        let read = local.columns
        var applied = false
        _ = try store.update(fallback: WorkBoards()) { data in
            guard let i = data.boards.firstIndex(where: { $0.id == board }), data.boards[i].columns == read else { return }
            data.boards[i].columns = columns
            if link.projectKey == nil { data.boards[i].name = snapshot.board.name }
            applied = true
        }
        if applied {
            local.columns = columns
            if link.projectKey == nil { local.name = snapshot.board.name }
        }
        return (applied, applied)
    }

    // MARK: - Cards

    /// Sub-tasks have no place of their own on space-erp: they join the description.
    static func fields(of card: WorkCard, column: String, native: Bool = false) -> SyncFields {
        if native {
            return SyncFields(
                title: card.title, markdown: card.notes, columnId: column, priority: card.priority.rawValue,
                progress: card.percent, archived: card.archived != nil, checklist: card.checklist
            )
        }
        var markdown = card.notes
        let items = (card.checklist ?? []).filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        if !items.isEmpty {
            let lines = items.map { "- [\($0.done ? "x" : " ")] \($0.text)" }.joined(separator: "\n")
            markdown += markdown.isEmpty || markdown.hasSuffix("\n") ? lines : "\n\(lines)"
        }
        return SyncFields(
            title: card.title, markdown: markdown, columnId: column,
            priority: card.priority.rawValue, progress: card.percent, archived: card.archived != nil
        )
    }

    private static func card(_ fields: SyncFields, id: UUID, over old: WorkCard?) -> WorkCard {
        let column = SyncID.local(fields.columnId)
        var card = old ?? WorkCard(id: id, columnID: column)
        card.columnID = column
        card.title = fields.title
        card.notes = fields.markdown
        card.checklist = fields.checklist
        card.priority = WorkCard.Priority(rawValue: fields.priority) ?? .normal
        card.progress = fields.progress
        card.archived = fields.archived ? (old?.archived ?? Date()) : nil
        return card
    }

    private func pull(_ task: SyncTask, into old: WorkCard?, id: UUID) -> Change {
        let card = Self.card(task.fields, id: id, over: old)
        // What this card reads as here, which may differ from what was sent.
        let base = SyncState.Card(serverID: task.id, version: task.version, fields: Self.fields(of: card, column: task.columnId, native: link.projectKey != nil))
        return Change(id: id, before: old, after: card, base: base)
    }

    private func push(
        _ card: WorkCard, fields: SyncFields, serverID: String, baseVersion: String?,
        state: inout SyncState, changes: inout [Change]
    ) async throws {
        for name in Self.images(in: fields.markdown) where !state.uploadedImages.contains(name) {
            guard let url = store.imageURL("images/\(name)", board: board) else { continue }
            try await server.upload(name, data: try Data(contentsOf: url))
            state.uploadedImages.insert(name)
        }
        let saved = try await server.put(serverID, baseVersion: baseVersion, fields: fields)
        let after = Self.card(saved.fields, id: card.id, over: card)
        // The server has it now, whether or not the card here can be updated.
        state.cards[card.id.uuidString] = .init(serverID: saved.id, version: saved.version, fields: Self.fields(of: after, column: saved.columnId, native: link.projectKey != nil))
        if after != card { changes.append(Change(id: card.id, before: card, after: after)) }
    }

    /// A field follows whoever changed it. Returns this side's text when both
    /// sides wrote different text.
    static func merge(mine: SyncFields, theirs: SyncFields, base: SyncFields?) -> (SyncFields, lost: SyncFields?) {
        guard let base else {
            let differs = mine.title != theirs.title || mine.markdown != theirs.markdown || mine.checklist != theirs.checklist
            return (theirs, differs ? mine : nil)
        }
        var result = theirs
        func take<V: Equatable>(_ path: WritableKeyPath<SyncFields, V>) {
            if mine[keyPath: path] != base[keyPath: path] { result[keyPath: path] = mine[keyPath: path] }
        }
        take(\.columnId); take(\.priority); take(\.progress); take(\.archived)
        var lost = false
        for path in [\SyncFields.title, \SyncFields.markdown] where mine[keyPath: path] != base[keyPath: path] {
            if theirs[keyPath: path] == base[keyPath: path] {
                result[keyPath: path] = mine[keyPath: path]
            } else if theirs[keyPath: path] != mine[keyPath: path] {
                lost = true
            }
        }
        if mine.checklist != base.checklist {
            if theirs.checklist == base.checklist { result.checklist = mine.checklist }
            else if theirs.checklist != mine.checklist { lost = true }
        }
        return (result, lost ? mine : nil)
    }

    private func apply(_ changes: [Change], state: inout SyncState) throws -> Bool {
        guard !changes.isEmpty else { return false }
        var applied: [Change] = []
        _ = try store.update(fallback: WorkBoards()) { data in
            guard let b = data.boards.firstIndex(where: { $0.id == board }) else { return }
            for change in changes {
                let index = data.boards[b].cards.firstIndex { $0.id == change.id }
                guard index.map({ data.boards[b].cards[$0] }) == change.before else { continue }
                switch (index, change.after) {
                case (let i?, let card?): data.boards[b].cards[i] = card
                case (let i?, nil): data.boards[b].cards.remove(at: i)
                case (nil, let card?): data.boards[b].cards.append(card)
                case (nil, nil): break
                }
                applied.append(change)
            }
        }
        for change in applied {
            if let base = change.base { state.cards[change.id.uuidString] = base }
        }
        // Removed because the server removed them: not a delete to send back.
        try store.clearDeleted(Set(applied.filter { $0.after == nil }.map(\.id)), board: board)
        return !applied.isEmpty
    }

    // MARK: - Order

    private func syncOrder(_ snapshot: SyncSnapshot, state: inout SyncState) async throws -> Bool {
        var moved: [UUID: [UUID]] = [:]
        let local = try loadBoard()
        for column in snapshot.columns {
            let theirs = snapshot.tasks.filter { $0.columnId == column.id && !$0.archived }.map(\.id)
            let columnID = SyncID.local(column.id)
            let mine = local.cards.filter { $0.columnID == columnID && $0.archived == nil }
                .compactMap { state.cards[$0.id.uuidString]?.serverID }
            let base = state.order[column.id] ?? []
            // Only cards all three know tell whether somebody reordered.
            let common = Set(mine).intersection(theirs).intersection(base)
            let before = base.filter(common.contains)
            if mine.filter(common.contains) != before, theirs.filter(common.contains) == before {
                try await server.reorder(column: column.id, ids: mine)
                state.order[column.id] = mine
            } else {
                if mine.filter(Set(theirs).contains) != theirs.filter(Set(mine).contains) {
                    moved[columnID] = theirs.map(SyncID.local)
                }
                state.order[column.id] = theirs
            }
        }
        guard !moved.isEmpty else { return false }
        _ = try store.update(fallback: WorkBoards()) { data in
            guard let b = data.boards.firstIndex(where: { $0.id == board }) else { return }
            for (column, order) in moved {
                let cards = data.boards[b].cards
                let slots = cards.indices.filter { cards[$0].columnID == column && cards[$0].archived == nil }
                let rank = Dictionary(order.enumerated().map { ($1, $0) }) { first, _ in first }
                let sorted = slots.map { cards[$0] }.enumerated().sorted {
                    (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset)
                }
                for (slot, entry) in zip(slots, sorted) { data.boards[b].cards[slot] = entry.element }
            }
        }
        return true
    }

    static func images(in markdown: String) -> [String] {
        MarkdownOutline.lines(of: markdown).compactMap { line in
            if case .image(let path) = line.kind { WorkBoardStore.imageName(path) } else { nil }
        }
    }
}
