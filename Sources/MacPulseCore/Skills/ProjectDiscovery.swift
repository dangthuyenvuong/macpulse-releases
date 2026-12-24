import Foundation

public struct ProjectEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let path: String?
    public let entryURL: URL
    public let lastActivity: Date?
    public let isApproximate: Bool

    public init(
        id: String,
        name: String,
        path: String?,
        entryURL: URL,
        lastActivity: Date?,
        isApproximate: Bool
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.entryURL = entryURL
        self.lastActivity = lastActivity
        self.isApproximate = isApproximate
    }
}

/// Reads the project lists that providers keep on disk. Every source is
/// bounded so a large history cannot stall the scan.
public enum ProjectDiscovery {
    public static let defaultLimit = 200
    public static let maxSessionFiles = 500

    private static let maxHeaderBytes = 65_536
    private static let maxJSONBytes = 1_000_000

    public static func scan(
        sources: [ProviderProjectSource],
        limit: Int = defaultLimit,
        fileManager: FileManager = .default
    ) -> [ProjectEntry] {
        var entries: [ProjectEntry] = []

        for source in sources {
            switch source {
            case .encodedDirectories(let url):
                entries += encodedDirectories(at: url, fileManager: fileManager)
            case .claudeProjects(let url):
                entries += claudeProjects(at: url, fileManager: fileManager)
            case .codexSessions(let url):
                entries += codexSessions(at: url, fileManager: fileManager)
            case .geminiProjects(let url):
                entries += geminiProjects(at: url, fileManager: fileManager)
            }
        }

        var newest: [String: ProjectEntry] = [:]
        for entry in entries {
            if let existing = newest[entry.id] {
                let existingDate = existing.lastActivity ?? .distantPast
                let entryDate = entry.lastActivity ?? .distantPast
                if entryDate > existingDate {
                    newest[entry.id] = entry
                }
            } else {
                newest[entry.id] = entry
            }
        }

        let sorted = newest.values.sorted { lhs, rhs in
            let left = lhs.lastActivity ?? .distantPast
            let right = rhs.lastActivity ?? .distantPast
            if left != right { return left > right }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return Array(sorted.prefix(max(0, limit)))
    }

    /// `-Users-me-Documents-app` and `Users-me-Documents-app` both mean
    /// `/Users/me/Documents/app`. The encoding is lossy for names containing
    /// dashes, so callers should flag entries whose path does not exist.
    public static func decodeEncodedPath(_ raw: String) -> String {
        var value = raw
        if value.hasPrefix("-") { value.removeFirst() }
        return "/" + value.replacingOccurrences(of: "-", with: "/")
    }

    // MARK: - Sources

    private static func encodedDirectories(at root: URL, fileManager: FileManager) -> [ProjectEntry] {
        directoryEntries(root, fileManager: fileManager).compactMap { url in
            guard isDirectory(url, fileManager: fileManager) else { return nil }

            let raw = url.lastPathComponent
            // Numeric folders are session/workspace ids, not project paths.
            guard !raw.allSatisfy(\.isNumber) else { return nil }

            let decoded = decodeEncodedPath(raw)
            let exists = fileManager.fileExists(atPath: decoded)
            return ProjectEntry(
                id: decoded,
                name: URL(fileURLWithPath: decoded).lastPathComponent,
                path: decoded,
                entryURL: url,
                lastActivity: modificationDate(url),
                isApproximate: !exists
            )
        }
    }

    private static func claudeProjects(at root: URL, fileManager: FileManager) -> [ProjectEntry] {
        directoryEntries(root, fileManager: fileManager).compactMap { directory in
            guard isDirectory(directory, fileManager: fileManager) else { return nil }

            let sessions = directoryEntries(directory, fileManager: fileManager)
                .filter { $0.pathExtension == "jsonl" }
                .sorted {
                    (modificationDate($0) ?? .distantPast) > (modificationDate($1) ?? .distantPast)
                }

            guard let newest = sessions.first else { return nil }

            let cwd = readJSONField("cwd", fromLinesOf: newest)
                ?? decodeEncodedPath(directory.lastPathComponent)
            return ProjectEntry(
                id: cwd,
                name: URL(fileURLWithPath: cwd).lastPathComponent,
                path: cwd,
                entryURL: directory,
                lastActivity: modificationDate(newest),
                isApproximate: !fileManager.fileExists(atPath: cwd)
            )
        }
    }

    private static func codexSessions(at root: URL, fileManager: FileManager) -> [ProjectEntry] {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [URL] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            files.append(url)
            if files.count >= maxSessionFiles { break }
        }

        var newest: [String: (date: Date?, file: URL)] = [:]
        for file in files {
            guard let cwd = readJSONField("cwd", fromFirstLineOf: file) else { continue }
            let date = modificationDate(file)
            if let existing = newest[cwd],
               (existing.date ?? .distantPast) > (date ?? .distantPast) {
                continue
            }
            newest[cwd] = (date, file)
        }

        return newest.map { cwd, value in
            ProjectEntry(
                id: cwd,
                name: URL(fileURLWithPath: cwd).lastPathComponent,
                path: cwd,
                entryURL: value.file,
                lastActivity: value.date,
                isApproximate: false
            )
        }
    }

    private static func geminiProjects(at root: URL, fileManager: FileManager) -> [ProjectEntry] {
        directoryEntries(root, fileManager: fileManager).compactMap { url in
            guard url.pathExtension == "json" else { return nil }
            guard let object = readJSONObject(at: url) else { return nil }

            let name = object["name"] as? String
            var path: String?

            if let resources = (object["projectResources"] as? [String: Any])?["resources"] as? [[String: Any]] {
                for resource in resources {
                    guard let gitFolder = resource["gitFolder"] as? [String: Any],
                          let uri = gitFolder["folderUri"] as? String
                    else { continue }
                    path = URL(string: uri)?.path
                        ?? uri.replacingOccurrences(of: "file://", with: "")
                    break
                }
            }

            let displayName = name
                ?? path.map { URL(fileURLWithPath: $0).lastPathComponent }
                ?? url.deletingPathExtension().lastPathComponent

            return ProjectEntry(
                id: path ?? url.path,
                name: displayName,
                path: path,
                entryURL: url,
                lastActivity: modificationDate(url),
                isApproximate: false
            )
        }
    }

    // MARK: - Helpers

    private static func directoryEntries(_ url: URL, fileManager: FileManager) -> [URL] {
        (try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    private static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private static func readJSONField(_ field: String, fromFirstLineOf url: URL) -> String? {
        guard let text = readHeader(url) else { return nil }
        guard let firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first else {
            return nil
        }
        guard let object = jsonObject(String(firstLine)) else { return nil }
        return jsonField(field, in: object)
    }

    private static func readJSONField(_ field: String, fromLinesOf url: URL) -> String? {
        guard let text = readHeader(url) else { return nil }
        for line in text.split(separator: "\n").prefix(200) {
            guard let object = jsonObject(String(line)) else { continue }
            if let value = jsonField(field, in: object) { return value }
        }
        return nil
    }

    private static func jsonField(_ field: String, in object: [String: Any]) -> String? {
        if let value = object[field] as? String { return value }
        if let payload = object["payload"] as? [String: Any],
           let value = payload[field] as? String {
            return value
        }
        return nil
    }

    private static func jsonObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func readHeader(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxHeaderBytes) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func readJSONObject(at url: URL) -> [String: Any]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxJSONBytes), !data.isEmpty else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
