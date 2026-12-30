import Foundation

/// The goal, features and roadmap of a project, as Markdown files in
/// `.macpulse/plan/` that the user and an AI both edit. A file is made only when
/// it is opened; symlinks are refused.
public struct PlanDocuments: Sendable {
    public struct Document: Identifiable, Equatable, Sendable {
        public let url: URL
        public let title: String
        public let exists: Bool

        public var id: String { url.lastPathComponent }
    }

    private static let standard: [(file: String, title: String, text: String)] = [
        ("muc-tieu.md", "Mục tiêu", """
        # Mục tiêu

        ## Muốn đạt được gì


        ## Cho ai


        ## Thế nào là thành công


        ## Giới hạn và quyết định đã chốt


        """),
        ("tinh-nang.md", "Tính năng", """
        # Tính năng

        ## Đã có


        ## Đang làm


        ## Muốn thêm


        """),
        ("lo-trinh.md", "Lộ trình", """
        # Lộ trình

        ## Giai đoạn hiện tại


        ## Tiếp theo


        ## Để sau


        """),
    ]

    private static let limit = 50

    /// `.macpulse/plan` of the project.
    public let folder: URL

    public init(root: URL) {
        folder = root.appendingPathComponent(".macpulse/plan", isDirectory: true)
    }

    /// The three standard documents, then any others in the folder.
    public func list() -> [Document] {
        let found = isSafe(folder) ? (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] : []
        let known = Self.standard.map { entry in
            let url = folder.appendingPathComponent(entry.file)
            return Document(url: url, title: entry.title, exists: found.contains(entry.file) && isSafe(url))
        }
        let others = found.sorted().filter { name in
            name.hasSuffix(".md") && !name.hasPrefix(".") && !Self.standard.contains { $0.file == name }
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
        return Document(url: url, title: title, exists: FileManager.default.fileExists(atPath: url.path))
    }

    private func isSafe(_ url: URL) -> Bool {
        let parent = folder.deletingLastPathComponent()
        return [parent, folder, url].allSatisfy {
            (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.type] as? FileAttributeType
                != .typeSymbolicLink
        }
    }
}
