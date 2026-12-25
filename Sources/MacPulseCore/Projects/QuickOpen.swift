import Foundation

/// A file the quick open list can offer.
public struct QuickOpenFile: Equatable, Sendable, Identifiable {
    public let path: String
    /// Relative to its root; with several roots it starts with the root's name.
    public let relativePath: String

    public var id: String { path }
    public var name: String { (relativePath as NSString).lastPathComponent }

    public init(path: String, relativePath: String) {
        self.path = path
        self.relativePath = relativePath
    }
}

public struct QuickOpenMatch: Equatable, Sendable {
    public let file: QuickOpenFile
    public let score: Int
    /// Offsets of the matched characters in `file.relativePath`.
    public let positions: [Int]

    public init(file: QuickOpenFile, score: Int = 0, positions: [Int] = []) {
        self.file = file
        self.score = score
        self.positions = positions
    }
}

/// Finds files by a few typed characters, as ⌘P does in VS Code.
public enum QuickOpen {
    public static let maxFiles = 50_000
    public static let maxResults = 50
    /// Left out where there is no `.gitignore` to say so.
    private static let skippedFolders: Set<String> = [
        ".git", "node_modules", ".build", "build", "dist", "DerivedData", "Pods", ".dart_tool",
        "target", ".next", ".venv", "venv", "__pycache__",
    ]
    private static let maxRepositoryDepth = 3

    // MARK: - Listing

    /// The files below each root. A repository leaves out what git ignores.
    public static func files(
        in roots: [(name: String, path: String)],
        limit: Int = maxFiles
    ) -> [QuickOpenFile] {
        var result: [QuickOpenFile] = []
        var seen: Set<String> = []
        for root in roots {
            for relative in relativePaths(in: root.path, depth: 0, limit: limit - result.count) {
                let path = root.path + "/" + relative
                guard seen.insert(path).inserted else { continue }
                let shown = roots.count > 1 ? root.name + "/" + relative : relative
                result.append(QuickOpenFile(path: path, relativePath: shown))
            }
        }
        return result
    }

    private static func relativePaths(in directory: String, depth: Int, limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        guard let listed = gitFiles(in: directory) else {
            return walk(directory, limit: limit)
        }
        var result: [String] = []
        for var entry in listed {
            guard result.count < limit, !Task.isCancelled else { break }
            if entry.hasSuffix("/") { entry.removeLast() }
            var isDirectory: ObjCBool = false
            // The index still names files that were deleted.
            guard FileManager.default.fileExists(atPath: directory + "/" + entry, isDirectory: &isDirectory)
            else { continue }
            if !isDirectory.boolValue {
                if (entry as NSString).lastPathComponent != ".DS_Store" { result.append(entry) }
            } else if depth < maxRepositoryDepth {
                // A submodule or a nested repository is one entry.
                result += relativePaths(
                    in: directory + "/" + entry, depth: depth + 1, limit: limit - result.count
                ).map { entry + "/" + $0 }
            }
        }
        return result
    }

    /// Nil when the folder is not in a repository or git cannot run.
    private static func gitFiles(in directory: String) -> [String]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // As in `GitStatus`: listing must neither start programs nor write.
        process.arguments = [
            "-C", directory, "--no-optional-locks", "-c", "core.fsmonitor=false",
            "ls-files", "-z", "--cached", "--others", "--exclude-standard",
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        // A conflicted file is listed once for each of its stages.
        var seen: Set<Substring> = []
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\0")
            .filter { seen.insert($0).inserted }
            .map(String.init)
    }

    private static func walk(_ directory: String, limit: Int) -> [String] {
        guard let enumerator = FileManager.default.enumerator(atPath: directory) else { return [] }
        var result: [String] = []
        var visited = 0
        while let relative = enumerator.nextObject() as? String {
            visited += 1
            guard result.count < limit, visited <= limit * 2, !Task.isCancelled else { break }
            let name = (relative as NSString).lastPathComponent
            if enumerator.fileAttributes?[.type] as? FileAttributeType == .typeDirectory {
                if skippedFolders.contains(name) { enumerator.skipDescendants() }
            } else if name != ".DS_Store" {
                result.append(relative)
            }
        }
        return result
    }

    // MARK: - Matching

    /// Best matches first. Words separated by spaces must all match.
    public static func search(
        _ query: String,
        in files: [QuickOpenFile],
        limit: Int = maxResults
    ) -> [QuickOpenMatch] {
        let words = query.split(whereSeparator: \.isWhitespace).map { $0.map(fold) }
        guard !words.isEmpty else { return [] }
        var matches: [QuickOpenMatch] = []
        for file in files {
            if Task.isCancelled { return [] }
            if let match = match(words, file) { matches.append(match) }
        }
        matches.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.file.relativePath.count != $1.file.relativePath.count {
                return $0.file.relativePath.count < $1.file.relativePath.count
            }
            return $0.file.relativePath < $1.file.relativePath
        }
        return Array(matches.prefix(limit))
    }

    private static func fold(_ character: Character) -> Character {
        character.lowercased().first ?? character
    }

    private static func match(_ words: [[Character]], _ file: QuickOpenFile) -> QuickOpenMatch? {
        let original = Array(file.relativePath)
        let folded = original.map(fold)
        let nameStart = (folded.lastIndex(of: "/") ?? -1) + 1
        var score = 0
        var positions: Set<Int> = []
        for word in words {
            // A match inside the file name beats one spread over the folders.
            if !word.contains("/"), let found = locate(word, folded, original, from: nameStart) {
                score += found.score + 1_000
                if folded.count - nameStart == word.count { score += 500 }
                else if found.positions.first == nameStart { score += 100 }
                positions.formUnion(found.positions)
            } else if let found = locate(word, folded, original, from: 0) {
                score += found.score
                positions.formUnion(found.positions)
            } else {
                return nil
            }
        }
        return QuickOpenMatch(file: file, score: score, positions: positions.sorted())
    }

    /// Matches `word` as a subsequence starting at `from`, preferring an
    /// unbroken run, then the starts of words.
    private static func locate(
        _ word: [Character],
        _ text: [Character],
        _ original: [Character],
        from: Int
    ) -> (score: Int, positions: [Int])? {
        guard word.count <= text.count - from else { return nil }

        func startsWord(_ index: Int) -> Bool {
            if index == from { return true }
            let before = original[index - 1]
            if "/_-. ".contains(before) { return true }
            return before.isLowercase && original[index].isUppercase
        }

        var best: (score: Int, positions: [Int])?
        for start in from...(text.count - word.count)
        where Array(text[start..<start + word.count]) == word {
            let value = word.count * 10 + (startsWord(start) ? 30 : 0)
            if value > (best?.score ?? 0) { best = (value, Array(start..<start + word.count)) }
        }
        if let best { return best }

        var positions: [Int] = []
        var value = 0
        var index = from
        for character in word {
            var next: Int?
            // The following character, else the next word start, else any.
            if let last = positions.last, last + 1 < text.count, text[last + 1] == character {
                next = last + 1
                value += 6
            } else if let found = (index..<text.count).first(where: { text[$0] == character && startsWord($0) }),
                      isSubsequence(word.dropFirst(positions.count + 1), of: text, after: found) {
                next = found
                value += 8
            } else {
                next = (index..<text.count).first { text[$0] == character }
                value += 1
            }
            guard let next else { return nil }
            positions.append(next)
            index = next + 1
        }
        if let first = positions.first, let last = positions.last {
            value -= min(last - first + 1 - word.count, 20) / 4
        }
        return (value, positions)
    }

    private static func isSubsequence(_ word: ArraySlice<Character>, of text: [Character], after: Int) -> Bool {
        var index = after + 1
        for character in word {
            guard let found = text[index...].firstIndex(of: character) else { return false }
            index = found + 1
        }
        return true
    }
}
