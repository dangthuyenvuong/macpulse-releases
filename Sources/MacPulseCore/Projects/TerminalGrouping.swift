public enum TerminalGrouping {
    /// Brings the members of each group together, where its first one is. Items
    /// without a group stay alone.
    public static func clusters<Item>(_ items: [Item], group: (Item) -> String?) -> [[Item]] {
        var result: [[Item]] = []
        var positions: [String: Int] = [:]
        for item in items {
            guard let name = group(item) else {
                result.append([item])
                continue
            }
            if let position = positions[name] {
                result[position].append(item)
            } else {
                positions[name] = result.count
                result.append([item])
            }
        }
        return result
    }
}
