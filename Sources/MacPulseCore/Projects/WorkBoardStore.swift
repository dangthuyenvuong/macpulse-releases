import Foundation

/// Keeps a project's boards inside the project, so they travel with it:
///
///     .macpulse/AGENTS.md                      how an AI is to work through the tasks
///     .macpulse/boards/index.json              order of the boards
///     .macpulse/boards/<board>/board.json      name, columns, templates, order of the tasks
///     .macpulse/boards/<board>/tasks/<id>.json one task
///     .macpulse/boards/<board>/images/<id>.png pictures used in descriptions
///
/// One file per task keeps git merges small. Which board is selected is personal,
/// so it stays beside the projects list. The folder may come from someone else's
/// repository: symlinks are refused and reads are bounded.
public struct WorkBoardStore: Sendable {
    public let folder: URL
    /// The single file boards were saved in before, beside the projects list.
    public let legacyFile: URL
    public let selectionFile: URL

    private static let fileLimit = 1024 * 1024
    private static let legacyLimit = 8 * 1024 * 1024
    private static let boardLimit = 100
    private static let cardLimit = 5000
    private static let imageLimit = 10 * 1024 * 1024

    private struct Index: Codable {
        var boards: [UUID]
    }

    private struct BoardFile: Codable, Equatable {
        var id: UUID
        var name: String
        var columns: [WorkBoard.Column]
        var templates: [WorkCard]?
        var taskOrder: [UUID]

        init(_ board: WorkBoard) {
            id = board.id
            name = board.name
            columns = board.columns
            templates = board.templates
            taskOrder = board.cards.map(\.id)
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
        return ["json", "json.migrated", "selected"].map {
            support.appendingPathComponent("\(project.uuidString).\($0)")
        }
    }

    /// Nil when nothing has been saved yet.
    public func load() throws -> WorkBoards? {
        try migrate()
        guard let boards = try read() else { return nil }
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

    private static func imageName(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "images" else { return nil }
        let name = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard name.count == 2, UUID(uuidString: String(name[0])) != nil,
              !name[1].isEmpty, name[1].allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return String(parts[1])
    }

    /// Only a picture added here is shown: descriptions may come from someone else.
    public func imageURL(_ path: String, board: UUID) -> URL? {
        guard let name = Self.imageName(path) else { return nil }
        let images = boardFolder(board).appendingPathComponent("images", isDirectory: true)
        let url = images.appendingPathComponent(name)
        let links = [folder.deletingLastPathComponent(), folder, boardFolder(board), images, url]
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

    // MARK: - Reading

    private var indexFile: URL { folder.appendingPathComponent("index.json") }

    public func boardFolder(_ id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func boardFile(_ id: UUID) -> URL { boardFolder(id).appendingPathComponent("board.json") }

    private func taskFolder(_ id: UUID) -> URL {
        boardFolder(id).appendingPathComponent("tasks", isDirectory: true)
    }

    private func taskFile(_ card: UUID, board: UUID) -> URL {
        taskFolder(board).appendingPathComponent("\(card.uuidString).json")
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

    private func readBoard(_ id: UUID) throws -> WorkBoard? {
        try refuseLink(boardFolder(id))
        guard let file = try decode(BoardFile.self, from: boardFile(id)), file.id == id,
              let first = file.columns.first else { return nil }
        let taskNames = try names(in: taskFolder(id)).filter { $0.hasSuffix(".json") }
        guard taskNames.count <= Self.cardLimit else { throw CocoaError(.fileReadTooLarge) }
        var cards: [UUID: WorkCard] = [:]
        for name in taskNames {
            guard let cardID = UUID(uuidString: String(name.dropLast(5))),
                  var card = try decode(WorkCard.self, from: taskFile(cardID, board: id)),
                  card.id == cardID else { continue }
            // Its column may have been removed on another branch.
            if !file.columns.contains(where: { $0.id == card.columnID }) { card.columnID = first.id }
            cards[cardID] = card
        }
        var board = WorkBoard(id: id, name: file.name)
        board.columns = file.columns
        board.templates = file.templates
        board.cards = file.taskOrder.compactMap { cards.removeValue(forKey: $0) }
        board.cards += cards.values.sorted {
            ($0.created ?? .distantPast, $0.id.uuidString) < ($1.created ?? .distantPast, $1.id.uuidString)
        }
        return board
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
                try encode(card, to: taskFile(card.id, board: board.id))
            }
            let file = BoardFile(board)
            if file != before.map(BoardFile.init) { try encode(file, to: boardFile(board.id)) }
            let kept = Set(file.taskOrder)
            for id in cards.keys where !kept.contains(id) {
                try remove(taskFile(id, board: board.id))
            }
        }
        if old?.map(\.id) != boards.map(\.id) {
            try encode(Index(boards: boards.map(\.id)), to: indexFile)
        }
        let kept = Set(boards.map(\.id))
        for board in old ?? [] where !kept.contains(board.id) {
            for card in board.cards { try remove(taskFile(card.id, board: board.id)) }
            try remove(boardFile(board.id))
            let images = boardFolder(board.id).appendingPathComponent("images", isDirectory: true)
            for name in try names(in: images) where Self.imageName("images/\(name)") != nil {
                try remove(images.appendingPathComponent(name))
            }
            // Files that are not ours keep their folder.
            for url in [images, taskFolder(board.id), boardFolder(board.id)]
            where try FileManager.default.fileExists(atPath: url.path) && names(in: url).isEmpty {
                try remove(url)
            }
        }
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
