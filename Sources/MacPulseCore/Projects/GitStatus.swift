import Foundation

public enum GitFileState: Equatable, Sendable {
    /// Untracked, or added and not committed yet.
    case new
    case ignored
    case modified
}

/// What git reports for the files below one folder.
public struct GitStatus: Equatable, Sendable {
    private let root: String
    private var states: [String: GitFileState] = [:]
    private var changedFolders: Set<String> = []
    /// Folders holding a new file; this wins over holding a modified one.
    private var newFolders: Set<String> = []

    public init(root: String = "") {
        self.root = root
    }

    /// Parses `git status --porcelain=v1 -z`. Paths are relative to the
    /// repository, and `prefix` is where `root` sits inside it.
    public init(porcelain: String, prefix: String, root: String) {
        self.root = root
        var fields = porcelain.split(separator: "\0").makeIterator()
        while let field = fields.next() {
            guard field.count > 3 else { continue }
            let code = field.prefix(2)
            // A rename or copy is followed by its old path.
            if code.contains("R") || code.contains("C") { _ = fields.next() }

            var path = String(field.dropFirst(3))
            guard path.hasPrefix(prefix) else { continue }
            path.removeFirst(prefix.count)
            if path.hasSuffix("/") { path.removeLast() }
            guard !path.isEmpty else { continue }

            let state: GitFileState = code == "!!" ? .ignored
                : code == "??" || code.first == "A" ? .new
                : .modified
            states[root + "/" + path] = state
            guard state != .ignored else { continue }
            var parent = path
            while let slash = parent.lastIndex(of: "/") {
                parent = String(parent[..<slash])
                if state == .new {
                    newFolders.insert(root + "/" + parent)
                } else {
                    changedFolders.insert(root + "/" + parent)
                }
            }
        }
    }

    public func state(of path: String) -> GitFileState? {
        if let state = states[path] { return state }
        if newFolders.contains(path) { return .new }
        if changedFolders.contains(path) { return .modified }
        // A wholly new or ignored folder is reported once, for all it holds.
        var parent = path
        while let slash = parent.lastIndex(of: "/") {
            parent = String(parent[..<slash])
            if parent.count <= root.count { break }
            if let state = states[parent], state != .modified { return state }
        }
        return nil
    }

    /// Empty when the folder is not in a repository or git cannot run.
    public static func load(directory: String) -> GitStatus {
        guard let prefix = run(["rev-parse", "--show-prefix"], in: directory),
              let porcelain = run(["status", "--porcelain=v1", "-z", "--ignored", "--", "."], in: directory)
        else { return GitStatus(root: directory) }
        return GitStatus(
            porcelain: porcelain,
            prefix: prefix.trimmingCharacters(in: .newlines),
            root: directory
        )
    }

    private static func run(_ arguments: [String], in directory: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // A repository's own config must not start a program just by being
        // opened, and reading status must not rewrite the index.
        process.arguments = ["-C", directory, "--no-optional-locks", "-c", "core.fsmonitor=false"] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
