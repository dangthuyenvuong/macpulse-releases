import Foundation

public struct ProjectFileNode: Identifiable, Hashable, Sendable {
    public let path: String
    public let name: String
    public let isDirectory: Bool

    public var id: String { path }

    public init(path: String, name: String, isDirectory: Bool) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
    }
}

public struct ProjectDirectoryListing: Equatable, Sendable {
    public let nodes: [ProjectFileNode]
    public let isTruncated: Bool
}

public enum ProjectFileContent: Equatable, Sendable {
    case text(String)
    case binary
    case tooLarge(bytes: Int)
    case unreadable(String)
}

/// Access to the files of a project. Listing and reading are bounded.
public enum ProjectFiles {
    public static let maxEntries = 2_000
    public static let maxTextBytes = 10_000_000
    /// Larger files are shown but not edited: every key would copy and compare the
    /// whole text, and an unsaved draft is written out with the window state.
    public static let maxEditableBytes = 1_000_000
    private static let hiddenNames: Set<String> = [".git", ".DS_Store"]

    /// One level of a folder: directories first, then files, in Finder order.
    public static func list(_ directory: URL, limit: Int = maxEntries) throws -> ProjectDirectoryListing {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { !hiddenNames.contains($0) }

        let nodes = names.map { name -> ProjectFileNode in
            let url = directory.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            return ProjectFileNode(path: url.path, name: name, isDirectory: isDirectory.boolValue)
        }
        .sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        return ProjectDirectoryListing(
            nodes: Array(nodes.prefix(limit)),
            isTruncated: nodes.count > limit
        )
    }

    /// Saves editor text, keeping the file's permissions, its byte order mark
    /// and, for a symbolic link, the link itself.
    public static func write(_ text: String, to url: URL) throws {
        let target = url.resolvingSymlinksInPath()
        let mark = Data([0xEF, 0xBB, 0xBF])
        var data = Data(text.utf8)
        let handle = try? FileHandle(forReadingFrom: target)
        if (try? handle?.read(upToCount: mark.count)) == mark, !data.starts(with: mark) {
            data = mark + data
        }
        try? handle?.close()

        let permissions = try? FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions]
        try data.write(to: target, options: .atomic)
        if let permissions {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
        }
    }

    public static func read(_ url: URL, maxBytes: Int = maxTextBytes) -> ProjectFileContent {
        do {
            let resolved = url.resolvingSymlinksInPath()
            let attributes = try FileManager.default.attributesOfItem(atPath: resolved.path)
            // Pipes and devices would block or never end.
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                return .unreadable("Đây không phải file thường.")
            }
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            guard size <= maxBytes else { return .tooLarge(bytes: size) }

            let data = try Data(contentsOf: resolved)
            guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                return .binary
            }
            return .text(text)
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }
}
