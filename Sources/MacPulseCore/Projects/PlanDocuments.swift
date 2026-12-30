import Foundation

/// The features of a project and the user's other plan documents, as Markdown
/// files in `.macpulse/plan/` that the user and an AI both edit. A file is made
/// only when it is opened or a feature is added; symlinks are refused.
public struct PlanDocuments: Sendable {
    public struct Document: Identifiable, Equatable, Sendable {
        public let url: URL
        public let title: String
        public let exists: Bool

        public var id: String { url.lastPathComponent }
    }

    static let featuresFile = "tinh-nang.md"
    static let done = "Đã có"
    static let wanted = "Muốn thêm"

    private static let standard: [(file: String, title: String, text: String)] = [
        (featuresFile, "Tính năng", """
        # Tính năng

        ## Đã có


        ## Đang làm


        ## Muốn thêm


        """),
    ]

    /// The goal and roadmap of an earlier version: no longer part of the plan.
    /// Their files are left where they are.
    private static let retired: Set<String> = ["muc-tieu.md", "lo-trinh.md"]

    private static let limit = 50
    static let featureLimit = 200
    private static let readLimit = 1_000_000

    /// `.macpulse/plan` of the project.
    public let folder: URL

    public init(root: URL) {
        folder = root.appendingPathComponent(".macpulse/plan", isDirectory: true)
    }

    /// The features document, then any others in the folder.
    public func list() -> [Document] {
        let found = isSafe(folder) ? (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] : []
        let known = Self.standard.map { entry in
            let url = folder.appendingPathComponent(entry.file)
            return Document(url: url, title: entry.title, exists: found.contains(entry.file) && isSafe(url))
        }
        let others = found.sorted().filter { name in
            name.hasSuffix(".md") && !name.hasPrefix(".") && !Self.retired.contains(name)
                && !Self.standard.contains { $0.file == name }
                && isSafe(folder.appendingPathComponent(name))
        }
        return known + others.prefix(Self.limit).map {
            Document(url: folder.appendingPathComponent($0), title: String($0.dropLast(3)), exists: true)
        }
    }

    /// Makes the document when it is not there yet.
    public func create(_ document: Document) throws {
        let parent = folder.deletingLastPathComponent()
        for url in [parent, folder, document.url] where !isSafe(url) {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: url.path])
        }
        guard !FileManager.default.fileExists(atPath: document.url.path) else { return }
        // A project folder that was moved or unmounted must not be made again.
        let root = parent.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = Self.standard.first { $0.file == document.id }?.text ?? "# \(document.title)\n\n"
        try Data(text.utf8).write(to: document.url, options: .withoutOverwriting)
    }

    /// A document of the user's own; nil when the name cannot be a file name.
    public func document(named name: String) -> Document? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.utf8.count <= 100, !title.hasPrefix("."), !title.contains("/") else { return nil }
        let url = folder.appendingPathComponent("\(title).md")
        guard !Self.retired.contains(url.lastPathComponent.lowercased()) else { return nil }
        return Document(url: url, title: title, exists: FileManager.default.fileExists(atPath: url.path))
    }

    public var featuresDocument: Document { list()[0] }

    /// A file too large or unreadable throws, so that it is not then written over.
    func read(_ url: URL) throws -> String {
        guard isSafe(url) else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: url.path])
        }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path))[.size] as? Int ?? 0
        guard size <= Self.readLimit else {
            throw CocoaError(.fileReadTooLarge, userInfo: [NSFilePathErrorKey: url.path])
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func isSafe(_ url: URL) -> Bool {
        let parent = folder.deletingLastPathComponent()
        return [parent, folder, url].allSatisfy {
            (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.type] as? FileAttributeType
                != .typeSymbolicLink
        }
    }
}
