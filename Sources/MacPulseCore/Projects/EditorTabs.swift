/// The file tabs of one project. At most one tab is a preview: the next file
/// opened takes its place until it is pinned.
public struct EditorTabs: Codable, Equatable, Sendable {
    public private(set) var paths: [String] = []
    public private(set) var preview: String?
    public private(set) var active: String?

    public init() {}

    /// Shows a file, as a preview when it has no tab yet.
    public mutating func open(_ path: String) {
        if !paths.contains(path) {
            if let preview, let index = paths.firstIndex(of: preview) {
                paths[index] = path
            } else {
                paths.append(path)
            }
            preview = path
        }
        active = path
    }

    public mutating func pin(_ path: String) {
        if preview == path { preview = nil }
    }

    public mutating func close(_ path: String) {
        guard let index = paths.firstIndex(of: path) else { return }
        paths.remove(at: index)
        pin(path)
        if active == path {
            active = paths.isEmpty ? nil : paths[min(index, paths.count - 1)]
        }
    }

    /// Follows renames; a nil path means the file is gone.
    public mutating func relocate(_ move: (String) -> String?) {
        for path in paths where move(path) == nil {
            close(path)
        }
        paths = paths.compactMap(move)
        preview = preview.flatMap(move)
        active = active.flatMap(move)
    }

    public mutating func keep(where isIncluded: (String) -> Bool) {
        relocate { isIncluded($0) ? $0 : nil }
    }
}
