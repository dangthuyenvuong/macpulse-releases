/// Picking several rows of the file tree.
public enum TreeSelection {
    /// The rows from the anchor to the head, both included, in the order shown.
    /// Just the head when the anchor is no longer on screen.
    public static func range(in rows: [String], anchor: String, head: String) -> [String] {
        guard let end = rows.firstIndex(of: head) else { return [] }
        let start = rows.firstIndex(of: anchor) ?? end
        return Array(rows[min(start, end)...max(start, end)])
    }

    /// Leaves out what a chosen folder already holds, so nothing is moved or
    /// deleted twice.
    public static func topmost(_ paths: [String]) -> [String] {
        let chosen = Set(paths)
        return paths.filter { path in
            var parent = path[...]
            while let slash = parent.lastIndex(of: "/"), slash != parent.startIndex {
                parent = parent[..<slash]
                if chosen.contains(String(parent)) { return false }
            }
            return true
        }
    }
}
