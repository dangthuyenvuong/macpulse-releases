import Foundation

/// One root folder of a project.
public struct WorkspaceFolder: Hashable, Sendable {
    public let name: String
    public let path: String

    public init(name: String? = nil, path: String) {
        self.path = path
        self.name = name ?? URL(fileURLWithPath: path).lastPathComponent
    }
}

public enum VSCodeWorkspaceError: Error, LocalizedError, Equatable {
    case unreadable
    case noFolders
    case tooManyFolders

    public var errorDescription: String? {
        switch self {
        case .unreadable: "Không đọc được file workspace."
        case .noFolders: "File workspace không có thư mục nào trên máy này."
        case .tooManyFolders: "Workspace chỉ chứa được tối đa \(VSCodeWorkspace.maxFolders) thư mục."
        }
    }
}

/// The folder list of a `.code-workspace` file.
public enum VSCodeWorkspace {
    public static let fileExtension = "code-workspace"
    public static let maxFolders = 50

    public static func isWorkspaceFile(_ path: String) -> Bool {
        URL(fileURLWithPath: path).pathExtension.lowercased() == fileExtension
    }

    /// Relative paths start at the file's own folder. Remote (`uri`) folders are skipped.
    public static func folders(at path: String) throws -> [WorkspaceFolder] {
        let file = URL(fileURLWithPath: path)
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_000_000,
              let data = try? Data(contentsOf: file),
              let object = RunConfigurations.parse(data)
        else { throw VSCodeWorkspaceError.unreadable }

        let base = file.deletingLastPathComponent()
        var seen = Set<String>()
        var folders: [WorkspaceFolder] = []
        for entry in object["folders"] as? [[String: Any]] ?? [] {
            guard let text = entry["path"] as? String, !text.isEmpty else { continue }
            let url = text.hasPrefix("/") ? URL(fileURLWithPath: text) : base.appendingPathComponent(text)
            let folder = url.standardizedFileURL.path
            guard seen.insert(folder).inserted else { continue }
            folders.append(WorkspaceFolder(name: entry["name"] as? String, path: folder))
            if folders.count == maxFolders { break }
        }
        guard !folders.isEmpty else { throw VSCodeWorkspaceError.noFolders }
        return folders
    }
}
