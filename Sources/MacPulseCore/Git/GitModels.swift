import Foundation

public struct GitChange: Hashable, Identifiable, Sendable {
    public enum Area: Hashable, Sendable {
        case conflict, staged, unstaged
    }

    public enum Kind: Hashable, Sendable {
        case modified, added, deleted, renamed, copied, typeChanged, untracked, conflicted
    }

    /// Relative to the repository root.
    public let path: String
    /// Where a renamed or copied file came from.
    public let originalPath: String?
    public let kind: Kind
    public let area: Area

    public var id: String { "\(area)\u{0}\(path)" }

    public init(path: String, originalPath: String? = nil, kind: Kind, area: Area) {
        self.path = path
        self.originalPath = originalPath
        self.kind = kind
        self.area = area
    }

    /// The letter VS Code shows beside the file.
    public var letter: String {
        switch kind {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .copied: "C"
        case .typeChanged: "T"
        case .untracked: "U"
        case .conflicted: "!"
        }
    }
}

/// `git status --porcelain=v2 --branch --show-stash -z`.
public struct GitWorkingState: Equatable, Sendable {
    /// Nil when HEAD is detached.
    public var branch: String?
    /// Nil before the first commit.
    public var head: String?
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    public var stashCount = 0
    public var conflicts: [GitChange] = []
    public var staged: [GitChange] = []
    public var unstaged: [GitChange] = []
    /// More files changed than are listed.
    public var isTruncated = false

    public static let maxChanges = 5000

    public init() {}

    public init(porcelain: String) {
        var fields = porcelain.split(separator: "\0").makeIterator()
        var count = 0
        while let field = fields.next() {
            if field.hasPrefix("# ") {
                readHeader(field.dropFirst(2))
                continue
            }
            // The old path of a rename is a field of its own and must be consumed.
            let original = field.hasPrefix("2 ") ? fields.next().map(String.init) : nil
            guard count < Self.maxChanges else {
                isTruncated = true
                continue
            }
            count += 1
            read(field, original: original)
        }
    }

    public var changeCount: Int { conflicts.count + staged.count + unstaged.count }

    private mutating func readHeader(_ header: Substring) {
        let parts = header.split(separator: " ").map(String.init)
        guard parts.count >= 2 else { return }
        switch parts[0] {
        case "branch.oid": head = parts[1] == "(initial)" ? nil : parts[1]
        case "branch.head": branch = parts[1] == "(detached)" ? nil : parts[1]
        case "branch.upstream": upstream = parts[1]
        case "branch.ab" where parts.count >= 3:
            ahead = abs(Int(parts[1]) ?? 0)
            behind = abs(Int(parts[2]) ?? 0)
        case "stash": stashCount = Int(parts[1]) ?? 0
        default: break
        }
    }

    private mutating func read(_ field: Substring, original: String?) {
        // The number of space-separated columns before the path.
        let columns: Int
        switch field.first {
        case "1": columns = 8
        case "2": columns = 9
        case "u": columns = 10
        case "?":
            unstaged.append(GitChange(path: String(field.dropFirst(2)), kind: .untracked, area: .unstaged))
            return
        default: return
        }
        let parts = field.split(separator: " ", maxSplits: columns, omittingEmptySubsequences: false)
        guard parts.count == columns + 1, parts[1].count == 2 else { return }
        let path = String(parts[columns])
        if field.first == "u" {
            conflicts.append(GitChange(path: path, kind: .conflicted, area: .conflict))
            return
        }
        let codes = Array(parts[1])
        if let kind = Self.kind(codes[0]) {
            let moved = kind == .renamed || kind == .copied
            staged.append(GitChange(path: path, originalPath: moved ? original : nil, kind: kind, area: .staged))
        }
        if let kind = Self.kind(codes[1]) {
            unstaged.append(GitChange(path: path, kind: kind, area: .unstaged))
        }
    }

    private static func kind(_ code: Character) -> GitChange.Kind? {
        switch code {
        case "M": .modified
        case "A": .added
        case "D": .deleted
        case "R": .renamed
        case "C": .copied
        case "T": .typeChanged
        default: nil
        }
    }
}

/// An unfinished operation that changes what commit and abort do.
public enum GitOperation: String, Sendable {
    case merge, rebase, cherryPick = "cherry-pick", revert
}

public struct GitCommit: Identifiable, Equatable, Sendable {
    public let id: String
    public let subject: String
    public let author: String
    public let relativeDate: String
    /// Not on the upstream branch yet.
    public var isUnpushed = false
}

public struct GitSnapshot: Equatable, Sendable {
    public var root: String
    public var state = GitWorkingState()
    public var operation: GitOperation?
    public var localBranches: [String] = []
    public var remoteBranches: [String] = []
    public var remotes: [String] = []
    public var history: [GitCommit] = []

    public init(root: String) {
        self.root = root
    }
}

public struct GitDiffLine: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable {
        case hunk, context, added, removed, note
    }

    public let id: Int
    public let kind: Kind
    public let text: String
    public let oldNumber: Int?
    public let newNumber: Int?
}

public struct GitDiff: Equatable, Sendable {
    public var lines: [GitDiffLine] = []
    public var isBinary = false
    public var isTruncated = false

    public static let maxLines = 5000

    public init() {}

    /// Parses a unified diff of one file. A conflicted file has a combined diff,
    /// with one marker column per parent.
    public init(unified: String) {
        var old = 0
        var new = 0
        /// Zero until the first hunk, so the file headers are skipped.
        var markers = 0
        for raw in unified.split(separator: "\n", omittingEmptySubsequences: false) {
            guard lines.count < Self.maxLines else {
                isTruncated = true
                break
            }
            if raw.hasPrefix("@@") {
                markers = raw.prefix { $0 == "@" }.count - 1
                let ranges = raw.split(separator: " ").dropFirst().prefix { !$0.hasPrefix("@") }
                func start(_ range: Substring?) -> Int {
                    Int(range?.dropFirst().split(separator: ",").first ?? "") ?? 0
                }
                old = start(ranges.first)
                new = start(ranges.last)
                append(.hunk, String(raw), nil, nil)
            } else if raw.hasPrefix("diff ") {
                markers = 0
            } else if markers == 0 {
                if raw.hasPrefix("Binary files") || raw.hasPrefix("GIT binary patch") { isBinary = true }
            } else if raw.hasPrefix("\\") {
                append(.note, "Không có dòng trống ở cuối file", nil, nil)
            } else if raw.count >= markers {
                let marks = raw.prefix(markers)
                let text = String(raw.dropFirst(markers))
                if marks.contains("-") {
                    append(.removed, text, old, nil)
                    old += 1
                } else if marks.contains("+") {
                    append(.added, text, nil, new)
                    new += 1
                } else {
                    append(.context, text, old, new)
                    old += 1
                    new += 1
                }
            }
        }
    }

    private mutating func append(_ kind: GitDiffLine.Kind, _ text: String, _ old: Int?, _ new: Int?) {
        lines.append(GitDiffLine(id: lines.count, kind: kind, text: text, oldNumber: old, newNumber: new))
    }
}
