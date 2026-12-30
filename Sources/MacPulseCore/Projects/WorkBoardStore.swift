import Foundation

/// Keeps a project's boards inside the project, so they travel with it:
///
///     .macpulse/AGENTS.md                      how an AI is to work through the tasks
///     .macpulse/boards/index.json              order of the boards
///     .macpulse/boards/<board>/board.json      name, columns, instructions, order of the tasks
///     .macpulse/boards/<board>/tasks/<id>.json one task
///     .macpulse/boards/<board>/archived/<id>.json an archived task, kept out of git
///     .macpulse/.gitignore                     says so
///     .macpulse/boards/<board>/images/<id>.png pictures used in descriptions
///     .macpulse/boards/<board>/archived/images/ those only archived tasks use
///
/// One file per task keeps git merges small. Which board is selected is personal,
/// so it stays beside the projects list. The folder may come from someone else's
/// repository: symlinks are refused and reads are bounded.
public struct WorkBoardStore: Sendable, Equatable {
    public let folder: URL
    /// The single file boards were saved in before, beside the projects list.
    public let legacyFile: URL
    public let selectionFile: URL

    private static let fileLimit = 1024 * 1024
    private static let legacyLimit = 8 * 1024 * 1024
    private static let boardLimit = 100
    private static let cardLimit = 5000
    private static let imageLimit = 10 * 1024 * 1024

    private static let ignoreText = "# Task đã lưu trữ chỉ nằm trên máy này.\nboards/*/archived/\n"

    private struct Index: Codable {
        var boards: [UUID]
    }

    private struct BoardFile: Codable, Equatable {
        var id: UUID
        var name: String
        var columns: [WorkBoard.Column]
        var templates: [WorkCard]?
        var instructions: String?
        var taskOrder: [UUID]

        init(_ board: WorkBoard) {
            id = board.id
            name = board.name
            columns = board.columns
            templates = board.templates
            instructions = board.instructions
            // Archived tasks are not in git, so the shared order does not name them.
            taskOrder = board.cards.filter { $0.archived == nil }.map(\.id)
        }
    }

    /// `root` is the project folder, or the first folder of a workspace.
    public init(projectsFile: URL, project: UUID, root: URL) {
        folder = root.appendingPathComponent(".macpulse/boards", isDirectory: true)
        let support = projectsFile.deletingLastPathComponent().appendingPathComponent("boards")
        legacyFile = support.appendingPathComponent("\(project.uuidString).json")
        selectionFile = support.appendingPathComponent("\(project.uuidString).selected")
    }

    /// What MacPulse itself keeps for a project, outside the project folder.
    public static func supportFiles(projectsFile: URL, project: UUID) -> [URL] {
        let support = projectsFile.deletingLastPathComponent().appendingPathComponent("boards")
        return ["json", "json.migrated", "selected", "selected.deletions.json"].map {
            support.appendingPathComponent("\(project.uuidString).\($0)")
        }
    }

    /// Nil when nothing has been saved yet.
    public func load() throws -> WorkBoards? {
        try migrate()
        guard let boards = try read() else { return nil }
        // A folder that cannot be written still shows its boards.
        try? fileArchived(boards)
        let selected = (try? String(contentsOf: selectionFile, encoding: .utf8)).flatMap(UUID.init)
        return WorkBoards(boards: boards, selectedID: selected)
    }

    /// Applies a change to what is on disk now, so edits made by others (git, another
    /// machine) are kept, and writes only the files that differ. `fallback` is used
    /// while nothing is saved; choosing a board alone creates no files in the project.
    public func update(fallback: WorkBoards, _ change: (inout WorkBoards) -> Void) throws -> (boards: WorkBoards, isSaved: Bool) {
        let saved = try load()
        var next = saved ?? fallback
        change(&next)
        let isSaved = saved != nil || next.boards != fallback.boards
        if isSaved { try write(next.boards, over: saved?.boards) }
        if let selected = next.selectedID, selected != saved?.selectedID {
            try FileManager.default.createDirectory(
                at: selectionFile.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(selected.uuidString.utf8).write(to: selectionFile, options: .atomic)
        }
        return (next, isSaved)
    }

    // MARK: - Pictures

    static func imageName(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "images" else { return nil }
        let name = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard name.count == 2, UUID(uuidString: String(name[0])) != nil,
              !name[1].isEmpty, name[1].allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return String(parts[1])
    }

    private func imageFolder(_ board: UUID, archived: Bool) -> URL {
        (archived ? archiveFolder(board) : boardFolder(board)).appendingPathComponent("images", isDirectory: true)
    }

    /// Only a picture added here is shown: descriptions may come from someone else.
    public func imageURL(_ path: String, board: UUID) -> URL? {
        guard let name = Self.imageName(path) else { return nil }
        return imageFile(name, board: board, archived: false) ?? imageFile(name, board: board, archived: true)
    }

    private func imageFile(_ name: String, board: UUID, archived: Bool) -> URL? {
        let images = imageFolder(board, archived: archived)
        let url = images.appendingPathComponent(name)
        let parents = [folder.deletingLastPathComponent(), folder, boardFolder(board)]
        let links = parents + (archived ? [archiveFolder(board)] : []) + [images, url]
        guard links.allSatisfy({ (try? refuseLink($0)) != nil }),
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size <= Self.imageLimit else { return nil }
        return url
    }

    /// Copies a picture into the board and returns what the description refers to it by.
    public func addImage(_ source: URL, board: UUID) throws -> String {
        let size = try source.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= Self.imageLimit else {
            throw CocoaError(.fileReadTooLarge, userInfo: [NSFilePathErrorKey: source.path])
        }
        let suffix = source.pathExtension.lowercased().filter { $0.isLetter || $0.isNumber }
        let path = "images/\(UUID().uuidString).\(suffix.isEmpty ? "png" : suffix)"
        let root = folder.deletingLastPathComponent().deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }
        let images = boardFolder(board).appendingPathComponent("images", isDirectory: true)
        for url in [folder.deletingLastPathComponent(), folder, boardFolder(board), images] { try makeFolder(url) }
        try Data(contentsOf: source).write(to: boardFolder(board).appendingPathComponent(path), options: .atomic)
        return path
    }

    /// The pictures written in these tasks' descriptions, among those added here.
    private static func imageNames(in cards: [WorkCard]) -> Set<String> {
        Set(cards.flatMap { MarkdownOutline.lines(of: $0.notes) }.compactMap { line in
            if case .image(let path) = line.kind { imageName(path) } else { nil }
        })
    }

    /// Keeps a picture that only archived tasks use where git does not look, and
    /// brings it back when a task that is not archived mentions it.
    private func fileImages(of board: WorkBoard) throws {
        let shared = (board.cards.filter { $0.archived == nil } + (board.templates ?? [])).map(\.notes)
        for name in Self.imageNames(in: board.cards) {
            let isShared = shared.contains { $0.contains(name) }
            // A shared picture is looked for among the archived ones, and the reverse.
            guard let source = imageFile(name, board: board.id, archived: isShared),
                  FileManager.default.fileExists(atPath: source.path) else { continue }
            if !isShared { try makeArchive(board.id) }
            let images = imageFolder(board.id, archived: !isShared)
            try makeFolder(images)
            let target = images.appendingPathComponent(name)
            try refuseLink(target)
            try remove(target)
            try FileManager.default.moveItem(at: source, to: target)
        }
    }

    /// Moves to the Trash every picture added here that no task or template of the
    /// board mentions. `keeping` is other text that may still need one.
    public func trashUnusedImages(
        board id: UUID, keeping: String = "",
        discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) throws {
        guard let board = try load()?.boards.first(where: { $0.id == id }) else { return }
        let mentions = (board.cards + (board.templates ?? [])).map(\.notes) + [keeping]
        for archived in [false, true] {
            for name in try names(in: imageFolder(id, archived: archived))
            where Self.imageName("images/\(name)") != nil && !mentions.contains(where: { $0.contains(name) }) {
                if let url = imageFile(name, board: id, archived: archived) { try discard(url) }
            }
        }
    }

    /// Deletes the pictures of removed tasks that nothing else on the board mentions.
    private func removeImages(of removed: [WorkCard], keptBy board: WorkBoard) throws {
        let names = Self.imageNames(in: removed)
        guard !names.isEmpty else { return }
        let notes = (board.cards + (board.templates ?? [])).map(\.notes)
        for name in names where !notes.contains(where: { $0.contains(name) }) {
            // Nil for a link or a folder that is not ours to delete from.
            for archived in [false, true] {
                if let url = imageFile(name, board: board.id, archived: archived) { try remove(url) }
            }
        }
    }

    // MARK: - Reading

    private var indexFile: URL { folder.appendingPathComponent("index.json") }

    public func boardFolder(_ id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func boardFile(_ id: UUID) -> URL { boardFolder(id).appendingPathComponent("board.json") }

    private func taskFolder(_ id: UUID) -> URL {
        boardFolder(id).appendingPathComponent("tasks", isDirectory: true)
    }

    private func archiveFolder(_ id: UUID) -> URL {
        boardFolder(id).appendingPathComponent("archived", isDirectory: true)
    }

    private func taskFile(_ card: UUID, board: UUID, archived: Bool = false) -> URL {
        (archived ? archiveFolder(board) : taskFolder(board)).appendingPathComponent("\(card.uuidString).json")
    }

    private func refuseLink(_ url: URL) throws {
        if (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeSymbolicLink {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    /// Nil when the file does not exist.
    private func decode<T: Decodable>(_ type: T.Type, from url: URL, limit: Int = fileLimit) throws -> T? {
        try refuseLink(url)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else {
            throw CocoaError(.fileReadTooLarge, userInfo: [NSFilePathErrorKey: url.path])
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            // Names the file, so a merge conflict can be found and fixed.
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    private func names(in url: URL) throws -> [String] {
        try refuseLink(url)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    private func read() throws -> [WorkBoard]? {
        try refuseLink(folder.deletingLastPathComponent())
        let index = try decode(Index.self, from: indexFile)
        let found = try names(in: folder).compactMap(UUID.init)
        var seen = Set<UUID>()
        // A board that a merge left out of the index still shows, after the others.
        let ids = ((index?.boards ?? []) + found).filter { seen.insert($0).inserted }
        guard ids.count <= Self.boardLimit else { throw CocoaError(.fileReadTooLarge) }
        let boards = try ids.compactMap(readBoard)
        return index == nil && boards.isEmpty ? nil : boards
    }

    /// What a linked board shows before its first sync. The same every time it is
    /// read, as nothing may have been written yet.
    private static func placeholderColumn(_ board: UUID) -> WorkBoard.Column {
        WorkBoard.Column(id: SyncID.local("placeholder:\(board.uuidString)"), name: "Cần làm")
    }

    private func readBoard(_ id: UUID) throws -> WorkBoard? {
        try refuseLink(boardFolder(id))
        guard let file = try decode(BoardFile.self, from: boardFile(id)),
              file.id == id, let first = file.columns.first else { return nil }
        let active = try taskIDs(in: taskFolder(id))
        // A task in both folders was reopened elsewhere and pulled: the shared one wins.
        let archived = try taskIDs(in: archiveFolder(id)).subtracting(active)
        guard active.count + archived.count <= Self.cardLimit else { throw CocoaError(.fileReadTooLarge) }
        var cards: [UUID: WorkCard] = [:]
        for (cardID, isArchived) in active.map({ ($0, false) }) + archived.map({ ($0, true) }) {
            guard var card = try decode(WorkCard.self, from: taskFile(cardID, board: id, archived: isArchived)),
                  card.id == cardID else { continue }
            // Its column may have been removed on another branch.
            if !file.columns.contains(where: { $0.id == card.columnID }) { card.columnID = first.id }
            cards[cardID] = card
        }
        var board = WorkBoard(id: id, name: file.name)
        board.columns = file.columns
        board.templates = file.templates
        board.instructions = file.instructions
        board.cards = file.taskOrder.compactMap { cards.removeValue(forKey: $0) }
        board.cards += cards.values.sorted {
            ($0.created ?? .distantPast, $0.id.uuidString) < ($1.created ?? .distantPast, $1.id.uuidString)
        }
        return board
    }

    private func taskIDs(in folder: URL) throws -> Set<UUID> {
        Set(try names(in: folder).filter { $0.hasSuffix(".json") }.compactMap { UUID(uuidString: String($0.dropLast(5))) })
    }

    // MARK: - space-erp

    private func linkFile(_ id: UUID) -> URL { boardFolder(id).appendingPathComponent("link.json") }
    private func projectKeyFile(_ id: UUID) -> URL { boardFolder(id).appendingPathComponent("sync-project.json") }

    public func syncProjectKey(board: UUID) -> String? {
        guard (try? refuseLink(folder.deletingLastPathComponent())) != nil,
              (try? refuseLink(folder)) != nil, (try? refuseLink(boardFolder(board))) != nil else { return nil }
        return (try? decode(String.self, from: projectKeyFile(board))) ?? nil
    }

    public func setSyncProjectKey(_ key: String, board: UUID) throws {
        for url in [folder.deletingLastPathComponent(), folder, boardFolder(board)] { try makeFolder(url) }
        if syncProjectKey(board: board) != key {
            try setIgnored(true, board: board, keepLegacyLink: false)
            try encode(key, to: projectKeyFile(board))
        }
    }

    private var boardDeletionsFile: URL { selectionFile.appendingPathExtension("deletions.json") }

    public func boardDeletions() throws -> [UUID: String] {
        try decode([UUID: String].self, from: boardDeletionsFile, limit: Self.legacyLimit) ?? [:]
    }

    public func recordBoardDeletion(_ id: UUID, key: String?) throws {
        var pending = try boardDeletions()
        pending[id] = key
        if pending.isEmpty { try remove(boardDeletionsFile) }
        else {
            try FileManager.default.createDirectory(at: boardDeletionsFile.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try encode(pending, to: boardDeletionsFile)
        }
    }

    private func deletedFile(_ id: UUID) -> URL { boardFolder(id).appendingPathComponent("deleted.json") }

    private func stateFile(_ board: UUID) -> URL {
        selectionFile.deletingPathExtension().appendingPathExtension("sync-\(board.uuidString).json")
    }

    private func retiredLinkFile(_ id: UUID) -> URL {
        boardFolder(id).appendingPathComponent(".legacy-erp")
    }

    public func isLegacyERPBoard(_ id: UUID) -> Bool {
        link(board: id) != nil || FileManager.default.fileExists(atPath: retiredLinkFile(id).path)
    }

    /// Retires credentials but keeps local board data and its existing Git ignore rules.
    public func retireERPLinks() throws {
        for id in linkedBoards() {
            let marker = retiredLinkFile(id)
            if !FileManager.default.fileExists(atPath: marker.path) { try encode(true, to: marker) }
            try remove(linkFile(id))
            try remove(deletedFile(id))
            try remove(stateFile(id))
        }
    }

    /// Nil when the board is not linked.
    public func link(board: UUID) -> BoardLink? {
        guard (try? refuseLink(folder.deletingLastPathComponent())) != nil,
              (try? refuseLink(folder)) != nil, (try? refuseLink(boardFolder(board))) != nil else { return nil }
        return (try? decode(BoardLink.self, from: linkFile(board))) ?? nil
    }

    /// The boards of this project that are linked, without reading their tasks.
    public func linkedBoards() -> [UUID] {
        ((try? names(in: folder)) ?? []).compactMap(UUID.init).filter { link(board: $0) != nil }
    }

    /// Whether this machine has synced this link before, or made it.
    public func hasSynced(board: UUID, link: BoardLink) -> Bool {
        let state = (try? decode(SyncState.self, from: stateFile(board), limit: Self.legacyLimit)) ?? nil
        return state?.server == link.server && state?.boardID == link.boardID
    }

    public func syncState(board: UUID, link: BoardLink) -> SyncState {
        let state = (try? decode(SyncState.self, from: stateFile(board), limit: Self.legacyLimit)) ?? nil
        guard let state, state.server == link.server, state.boardID == link.boardID,
              state.projectKey == link.projectKey else {
            var fresh = SyncState(server: link.server, boardID: link.boardID)
            fresh.projectKey = link.projectKey
            return fresh
        }
        return state
    }

    public func saveSyncState(_ state: SyncState, board: UUID) throws {
        let file = stateFile(board)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(state)
        if (try? Data(contentsOf: file)) == data { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    public func deletedCards(board: UUID) -> Set<UUID> {
        Set(((try? decode([UUID].self, from: deletedFile(board))) ?? nil) ?? [])
    }

    public func clearDeleted(_ cards: Set<UUID>, board: UUID) throws {
        let all = deletedCards(board: board)
        let left = all.subtracting(cards)
        guard left != all else { return }
        if left.isEmpty { try remove(deletedFile(board)) }
        else { try encode(left.sorted { $0.uuidString < $1.uuidString }, to: deletedFile(board)) }
    }

    public func writeImage(_ data: Data, name: String, board: UUID) throws {
        guard data.count <= Self.imageLimit, Self.imageName("images/\(name)") != nil else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let images = imageFolder(board, archived: false)
        for url in [folder.deletingLastPathComponent(), folder, boardFolder(board), images] { try makeFolder(url) }
        let file = images.appendingPathComponent(name)
        try refuseLink(file)
        try data.write(to: file, options: .atomic)
    }

    public func addRemoteBoard(_ snapshot: SyncSnapshot, key: String) throws {
        guard let id = UUID(uuidString: snapshot.board.id), !snapshot.columns.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try setSyncProjectKey(key, board: id)
        var board = WorkBoard(id: id, name: snapshot.board.name)
        board.instructions = snapshot.board.instructions
        board.columns = snapshot.columns.map {
            var column = WorkBoard.Column(id: SyncID.local($0.id), name: $0.title)
            column.autoCompleteOnMove = $0.autoComplete
            return column
        }
        _ = try update(fallback: WorkBoards(boards: [], selectedID: nil)) { data in
            guard !data.boards.contains(where: { $0.id == id }) else { return }
            data.boards.append(board)
            if data.selectedID == nil { data.selectedID = id }
        }
    }

    /// Adds a board for a link just made, and keeps everything but the link out of git.
    public func addLinkedBoard(_ link: BoardLink, fallback: WorkBoards) throws -> WorkBoards {
        let id = SyncID.local(link.boardID)
        let root = folder.deletingLastPathComponent().deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }
        for url in [folder.deletingLastPathComponent(), folder, boardFolder(id)] { try makeFolder(url) }
        // Ignored before the key is written, so there is never a moment git sees the tasks.
        try setIgnored(true, board: id)
        try encode(link, to: linkFile(id))
        let result = try update(fallback: fallback) { data in
            if !data.boards.contains(where: { $0.id == id }) {
                var board = WorkBoard(id: id, name: link.name)
                board.columns = [Self.placeholderColumn(id)]
                board.instructions = WorkBoard.defaultInstructions
                data.boards.append(board)
            }
            data.selectedID = id
        }
        try saveSyncState(syncState(board: id, link: link), board: id)
        return result.boards
    }

    /// Keeps the board and its tasks, as an ordinary board again.
    public func removeLink(board: UUID) throws {
        guard FileManager.default.fileExists(atPath: linkFile(board).path) else { return }
        try remove(linkFile(board))
        try remove(deletedFile(board))
        try remove(stateFile(board))
        try setIgnored(false, board: board)
    }

    private func setIgnored(_ ignored: Bool, board: UUID, keepLegacyLink: Bool = true) throws {
        let file = folder.deletingLastPathComponent().appendingPathComponent(".gitignore")
        try refuseLink(file)
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? Self.ignoreText
        let added = ["boards/\(board.uuidString)/*", "!boards/\(board.uuidString)/link.json"]
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        lines.removeAll { added.contains($0) }
        if ignored { lines += keepLegacyLink ? added : Array(added.prefix(1)) }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file, options: .atomic)
    }

    // MARK: - Writing

    private func encode<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        guard data.count <= Self.fileLimit else {
            throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSFilePathErrorKey: url.path])
        }
        try refuseLink(url)
        try data.write(to: url, options: .atomic)
    }

    private func makeFolder(_ url: URL) throws {
        try refuseLink(url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private func write(_ boards: [WorkBoard], over old: [WorkBoard]?) throws {
        // A project folder that was moved or unmounted must not be made again.
        let root = folder.deletingLastPathComponent().deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }
        guard boards.count <= Self.boardLimit, boards.allSatisfy({ $0.cards.count <= Self.cardLimit }) else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try makeFolder(folder.deletingLastPathComponent())
        try makeFolder(folder)
        // Written once; what the user changes in it, or puts in its place, stays.
        let rules = folder.deletingLastPathComponent().appendingPathComponent("AGENTS.md")
        if (try? FileManager.default.attributesOfItem(atPath: rules.path)) == nil {
            try Data(WorkBoardRules.text.utf8).write(to: rules, options: .atomic)
        }
        let previous = Dictionary((old ?? []).map { ($0.id, $0) }) { first, _ in first }
        for board in boards {
            let before = previous[board.id]
            guard board != before else { continue }
            try makeFolder(boardFolder(board.id))
            try makeFolder(taskFolder(board.id))
            let cards = Dictionary((before?.cards ?? []).map { ($0.id, $0) }) { first, _ in first }
            for card in board.cards where cards[card.id] != card {
                let isArchived = card.archived != nil
                if isArchived { try makeArchive(board.id) }
                try encode(card, to: taskFile(card.id, board: board.id, archived: isArchived))
                try remove(taskFile(card.id, board: board.id, archived: !isArchived))
            }
            let file = BoardFile(board)
            if file != before.map(BoardFile.init) { try encode(file, to: boardFile(board.id)) }
            let kept = Set(board.cards.map(\.id))
            let removed = cards.keys.filter { !kept.contains($0) }
            // Noted first: a task file that is only missing is brought back by sync.
            if !removed.isEmpty, link(board: board.id) != nil || syncProjectKey(board: board.id) != nil {
                try encode(deletedCards(board: board.id).union(removed).sorted { $0.uuidString < $1.uuidString },
                           to: deletedFile(board.id))
            }
            for id in removed {
                try removeTask(id, board: board.id)
            }
            try removeImages(of: cards.values.filter { !kept.contains($0.id) }, keptBy: board)
            try fileImages(of: board)
        }
        if old?.map(\.id) != boards.map(\.id) {
            try encode(Index(boards: boards.map(\.id)), to: indexFile)
        }
        let kept = Set(boards.map(\.id))
        for board in old ?? [] where !kept.contains(board.id) {
            for card in board.cards { try removeTask(card.id, board: board.id) }
            // Removing a board here unlinks it; its tasks stay on space-erp.
            try removeLink(board: board.id)
            if syncProjectKey(board: board.id) != nil {
                try setIgnored(false, board: board.id)
                try remove(projectKeyFile(board.id))
            }
            try remove(retiredLinkFile(board.id))
            try remove(boardFile(board.id))
            let images = [false, true].map { imageFolder(board.id, archived: $0) }
            try refuseLink(archiveFolder(board.id))
            for folder in images {
                for name in try names(in: folder) where Self.imageName("images/\(name)") != nil {
                    try remove(folder.appendingPathComponent(name))
                }
            }
            // Files that are not ours keep their folder.
            for url in images + [taskFolder(board.id), archiveFolder(board.id), boardFolder(board.id)]
            where try FileManager.default.fileExists(atPath: url.path) && names(in: url).isEmpty {
                try remove(url)
            }
        }
    }

    /// The folder of archived tasks, and the line that keeps it out of git. The
    /// ignore file is written once and then belongs to the user.
    private func makeArchive(_ board: UUID) throws {
        let ignore = folder.deletingLastPathComponent().appendingPathComponent(".gitignore")
        if (try? FileManager.default.attributesOfItem(atPath: ignore.path)) == nil {
            try Data(Self.ignoreText.utf8).write(to: ignore, options: .atomic)
        }
        try makeFolder(archiveFolder(board))
    }

    /// Moves task files that sit in the wrong folder: saved by an earlier version,
    /// or changed outside the app.
    private func fileArchived(_ boards: [WorkBoard]) throws {
        for board in boards {
            for card in board.cards {
                let isArchived = card.archived != nil
                let wrong = taskFile(card.id, board: board.id, archived: !isArchived)
                guard FileManager.default.fileExists(atPath: wrong.path) else { continue }
                let right = taskFile(card.id, board: board.id, archived: isArchived)
                if isArchived {
                    try makeArchive(board.id)
                    try remove(right)
                } else if FileManager.default.fileExists(atPath: right.path) {
                    // The archived copy is out of date.
                    try remove(wrong)
                    continue
                } else {
                    try makeFolder(taskFolder(board.id))
                }
                try FileManager.default.moveItem(at: wrong, to: right)
            }
            try fileImages(of: board)
        }
    }

    private func removeTask(_ card: UUID, board: UUID) throws {
        try remove(taskFile(card, board: board))
        try remove(taskFile(card, board: board, archived: true))
    }

    private func remove(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    /// Moves boards saved by an earlier version into the project. The old file is
    /// renamed, not deleted. Boards already in the project win.
    private func migrate() throws {
        guard let legacy = try decode(WorkBoards.self, from: legacyFile, limit: Self.legacyLimit) else { return }
        let saved = try read()
        let known = Set((saved ?? []).map(\.id))
        let added = legacy.boards.filter {
            !known.contains($0.id) && (saved == nil || !$0.cards.isEmpty || $0.templates?.isEmpty == false)
        }
        if saved == nil || !added.isEmpty {
            try write((saved ?? []) + added, over: saved)
        }
        if saved == nil, let selected = legacy.selectedID {
            try Data(selected.uuidString.utf8).write(to: selectionFile, options: .atomic)
        }
        let backup = legacyFile.appendingPathExtension("migrated")
        try remove(backup)
        try FileManager.default.moveItem(at: legacyFile, to: backup)
    }
}
