import Foundation

/// Cutting a script into statements, since the server runs one at a time.
public enum SQLScript {
    /// Splits at semicolons outside quotes, dollar quotes and comments.
    /// Pieces holding only comments are dropped.
    public static func statements(_ script: String) -> [String] {
        split(script).filter { !$0.code.isEmpty }.map(\.text)
    }

    /// Whether text reads as a whole statement rather than a WHERE condition.
    public static func isStatement(_ text: String) -> Bool {
        let first = split(text).first { !$0.code.isEmpty }?.code.lowercased()
            .split { !$0.isLetter }.first
        let starts = [
            "select", "with", "values", "table", "show", "explain", "insert", "update", "delete",
            "create", "alter", "drop", "truncate", "begin", "do", "call", "set", "grant", "revoke",
        ]
        return first.map { starts.contains(String($0)) } ?? false
    }

    /// The line at a UTF-16 offset, and whether it looks like only a piece of
    /// a statement that goes on over other lines.
    public static func line(in script: String, at offset: Int) -> (text: String, isPartial: Bool) {
        let text = script as NSString
        let range = text.lineRange(for: NSRange(location: min(max(offset, 0), text.length), length: 0))
        func code(_ part: String) -> [String] {
            part.components(separatedBy: .newlines)
                .map { ($0.components(separatedBy: "--").first ?? "").trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        let line = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        let startsHere = code(text.substring(to: range.location)).last?.hasSuffix(";") ?? true
        let endsHere = code(line).last?.hasSuffix(";") == true
            || code(text.substring(from: NSMaxRange(range))).isEmpty
        return (line, !(startsHere && endsHere))
    }

    /// Whether a statement can destroy data: DROP, TRUNCATE, or a DELETE or
    /// UPDATE without WHERE.
    public static func isDestructive(_ statement: String) -> Bool {
        let words = split(statement).flatMap {
            $0.code.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "_" }
        }
        switch words.first {
        case "drop", "truncate": return true
        case "delete", "update": return !words.contains("where")
        case "alter": return words.contains("drop")
        default: return false
        }
    }

    /// `code` is the statement without comments and quoted text.
    private static func split(_ script: String) -> [(text: String, code: String)] {
        let characters = Array(script)
        var result: [(String, String)] = []
        var start = 0
        var code = ""
        var index = 0

        func next(_ offset: Int = 1) -> Character? {
            index + offset < characters.count ? characters[index + offset] : nil
        }

        func finish(_ end: Int) {
            let text = String(characters[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            result.append((text, code.trimmingCharacters(in: .whitespacesAndNewlines)))
            code = ""
        }

        while index < characters.count {
            let character = characters[index]
            if character == "-", next() == "-" {
                while index < characters.count, !characters[index].isNewline { index += 1 }
                code += " "
            } else if character == "/", next() == "*" {
                // PostgreSQL's block comments nest.
                var depth = 0
                repeat {
                    if characters[index] == "/", next() == "*" {
                        depth += 1
                        index += 2
                    } else if characters[index] == "*", next() == "/" {
                        depth -= 1
                        index += 2
                    } else {
                        index += 1
                    }
                } while depth > 0 && index < characters.count
                code += " "
            } else if character == "'" || character == "\"" {
                // Only E'…' strings escape with a backslash; doubled quotes
                // simply close and reopen.
                let escapes = character == "'" && index > 0 && "eE".contains(characters[index - 1])
                    && (index == 1 || !isWord(characters[index - 2]))
                index += 1
                while index < characters.count, characters[index] != character {
                    index += escapes && characters[index] == "\\" ? 2 : 1
                }
                index += 1
                code += " _ "
            } else if character == "$", index == 0 || !isWord(characters[index - 1]),
                      let tag = dollarTag(characters, at: index) {
                index += tag.count
                while index < characters.count,
                      !(characters[index] == "$" && characters[index...].starts(with: tag)) {
                    index += 1
                }
                index += tag.count
                code += " _ "
            } else if character == ";" {
                finish(index)
                index += 1
                start = index
            } else {
                code.append(character)
                index += 1
            }
        }
        if start < characters.count { finish(characters.count) }
        return result
    }

    private static func isWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    /// The `$$` or `$name$` opening a dollar quote, not a `$1` parameter.
    private static func dollarTag(_ characters: [Character], at start: Int) -> [Character]? {
        var index = start + 1
        while index < characters.count, isWord(characters[index]) {
            if index == start + 1, characters[index].isNumber { return nil }
            index += 1
        }
        guard index < characters.count, characters[index] == "$" else { return nil }
        return Array(characters[start...index])
    }
}

/// The script files of one project.
public struct ScriptStore: Sendable {
    public static let sizeLimit = 1_000_000

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func list() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        return files.filter { $0.pathExtension.lowercased() == "sql" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { folder.appendingPathComponent($0.lastPathComponent) }
    }

    public func create() throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var number = 1
        var url = file("Script \(number)")
        while FileManager.default.fileExists(atPath: url.path) {
            number += 1
            url = file("Script \(number)")
        }
        try Data().write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Nil for a file too large or not text, which must then not be overwritten.
    public func read(_ url: URL) -> String? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= Self.sizeLimit, let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    /// Fails rather than replacing another script.
    public func rename(_ url: URL, to name: String) throws -> URL {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".sql") { name.removeLast(4) }
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let target = file(name)
        if target != url { try FileManager.default.moveItem(at: url, to: target) }
        return target
    }

    private func file(_ name: String) -> URL {
        folder.appendingPathComponent(name + ".sql")
    }
}
