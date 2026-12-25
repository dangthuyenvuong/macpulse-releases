import Foundation

/// Changes the `folders` of a `.code-workspace` file. The file is edited in place,
/// so its comments, settings and tasks stay as the user wrote them.
extension VSCodeWorkspace {
    /// Adds the folders that are not listed yet.
    public static func add(_ paths: [String], toFileAt path: String) throws {
        try edit(path) { text, base in
            var listed = Set(try entries(in: text).elements.compactMap { resolve(text, $0, base: base) })
            for folder in paths.map(standardize) where listed.insert(folder).inserted {
                guard listed.count <= maxFolders else { throw VSCodeWorkspaceError.tooManyFolders }
                try insert(folder, into: &text, base: base)
            }
        }
    }

    /// Takes a folder off the list. The folder on disk is not touched.
    public static func remove(_ folder: String, fromFileAt path: String) throws {
        let folder = standardize(folder)
        try edit(path) { text, base in
            while true {
                let list = try entries(in: text)
                guard let index = list.elements.firstIndex(where: { resolve(text, $0, base: base) == folder })
                else { return }
                guard list.elements.count > 1 else { throw VSCodeWorkspaceError.noFolders }
                let element = list.elements[index]
                if index < list.elements.count - 1, let comma = element.comma {
                    var end = comma + 1
                    while end < text.count, isSpace(text[end]) { end += 1 }
                    text.removeSubrange(element.start..<end)
                } else {
                    var start = element.start
                    while start > 0, isSpace(text[start - 1]) { start -= 1 }
                    text.removeSubrange(start..<(element.comma.map { $0 + 1 } ?? element.end))
                    if let comma = list.elements[index - 1].comma { text.remove(at: comma) }
                }
            }
        }
    }

    /// Writes a new workspace file holding `folders`.
    public static func create(at path: String, folders: [String]) throws {
        let base = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path
        var seen = Set<String>()
        let entries = folders.map(standardize).filter { seen.insert($0).inserted }
            .map { "\t\t" + entry(for: $0, base: base) }
        guard !entries.isEmpty else { throw VSCodeWorkspaceError.noFolders }
        let text = "{\n\t\"folders\": [\n\(entries.joined(separator: ",\n"))\n\t],\n\t\"settings\": {}\n}\n"
        try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    // MARK: - Text

    private struct Element {
        var start: Int
        var end: Int
        /// The comma that follows, if there is one.
        var comma: Int?
    }

    private static func edit(_ path: String, _ change: (inout [UInt8], String) throws -> Void) throws {
        // Through a link, so that writing does not replace the link with a file.
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_000_000,
              let data = try? Data(contentsOf: file),
              RunConfigurations.parse(data) != nil
        else { throw VSCodeWorkspaceError.unreadable }

        var text = [UInt8](data)
        try change(&text, URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path)
        guard text != [UInt8](data) else { return }
        // Never leave behind a file that VS Code could not open.
        guard RunConfigurations.parse(Data(text)) != nil else { throw VSCodeWorkspaceError.unreadable }
        try Data(text).write(to: file, options: .atomic)
    }

    private static func standardize(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static func resolve(_ text: [UInt8], _ element: Element, base: String) -> String? {
        guard let object = RunConfigurations.parse(Data(text[element.start..<element.end])),
              let path = object["path"] as? String, !path.isEmpty
        else { return nil }
        return standardize(path.hasPrefix("/") ? path : base + "/" + path)
    }

    /// Relative where VS Code would be: inside the same home or volume folder.
    private static func entry(for folder: String, base: String) -> String {
        let from = URL(fileURLWithPath: base).pathComponents
        let to = URL(fileURLWithPath: folder).pathComponents
        let shared = zip(from, to).prefix { $0 == $1 }.count
        var path = folder
        if shared >= 3 || shared == from.count {
            let parts = Array(repeating: "..", count: from.count - shared) + to.dropFirst(shared)
            path = parts.isEmpty ? "." : parts.joined(separator: "/")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let quoted = (try? encoder.encode(path)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return "{ \"path\": \(quoted) }"
    }

    private static func insert(_ folder: String, into text: inout [UInt8], base: String) throws {
        let list = try entries(in: text)
        let value = entry(for: folder, base: base)
        guard let last = list.elements.last else {
            text.insert(contentsOf: "\n\t\t\(value)\n\t".utf8, at: list.open + 1)
            return
        }
        var lineStart = last.start
        while lineStart > 0, text[lineStart - 1] == 0x20 || text[lineStart - 1] == 0x09 { lineStart -= 1 }
        let startsLine = lineStart > 0 && text[lineStart - 1] == 0x0A
        let gap = startsLine ? "\n" + String(decoding: text[lineStart..<last.start], as: UTF8.self) : " "
        if let comma = last.comma {
            text.insert(contentsOf: (gap + value + ",").utf8, at: comma + 1)
        } else {
            text.insert(contentsOf: ("," + gap + value).utf8, at: last.end)
        }
    }

    /// Where the `[` of the top level `folders` list and each of its items are.
    private static func entries(in text: [UInt8]) throws -> (open: Int, elements: [Element]) {
        var index = skipBlank(text, text.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0)
        guard index < text.count, text[index] == UInt8(ascii: "{") else { throw VSCodeWorkspaceError.unreadable }
        index = skipBlank(text, index + 1)
        while index < text.count, text[index] == UInt8(ascii: "\"") {
            let keyEnd = skipValue(text, index)
            let key = text[index..<keyEnd]
            index = skipBlank(text, keyEnd)
            guard index < text.count, text[index] == UInt8(ascii: ":") else { break }
            index = skipBlank(text, index + 1)
            if key.elementsEqual("\"folders\"".utf8), index < text.count, text[index] == UInt8(ascii: "[") {
                let open = index
                var elements: [Element] = []
                index = skipBlank(text, open + 1)
                while index < text.count, text[index] != UInt8(ascii: "]") {
                    var element = Element(start: index, end: skipValue(text, index))
                    guard element.end > element.start else { throw VSCodeWorkspaceError.unreadable }
                    index = skipBlank(text, element.end)
                    if index < text.count, text[index] == UInt8(ascii: ",") {
                        element.comma = index
                        index = skipBlank(text, index + 1)
                    }
                    elements.append(element)
                }
                return (open, elements)
            }
            index = skipBlank(text, skipValue(text, index))
            if index < text.count, text[index] == UInt8(ascii: ",") { index = skipBlank(text, index + 1) }
        }
        throw VSCodeWorkspaceError.unreadable
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    /// Past spaces and comments.
    private static func skipBlank(_ text: [UInt8], _ start: Int) -> Int {
        var index = start
        while index < text.count {
            let next = index + 1 < text.count ? text[index + 1] : 0
            if isSpace(text[index]) {
                index += 1
            } else if text[index] == UInt8(ascii: "/"), next == UInt8(ascii: "/") {
                while index < text.count, text[index] != 0x0A { index += 1 }
            } else if text[index] == UInt8(ascii: "/"), next == UInt8(ascii: "*") {
                index += 2
                while index + 1 < text.count,
                      !(text[index] == UInt8(ascii: "*") && text[index + 1] == UInt8(ascii: "/")) {
                    index += 1
                }
                index = min(index + 2, text.count)
            } else {
                break
            }
        }
        return index
    }

    /// Past the string, object, list or word that starts here.
    private static func skipValue(_ text: [UInt8], _ start: Int) -> Int {
        var index = start
        var depth = 0
        while index < text.count {
            switch text[index] {
            case UInt8(ascii: "\""):
                index += 1
                while index < text.count, text[index] != UInt8(ascii: "\"") {
                    index += text[index] == UInt8(ascii: "\\") ? 2 : 1
                }
                index = min(index + 1, text.count)
                if depth == 0 { return index }
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                index += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                if depth == 0 { return index }
                depth -= 1
                index += 1
                if depth == 0 { return index }
            case UInt8(ascii: "/") where depth > 0:
                index = max(skipBlank(text, index), index + 1)
            case let byte where depth == 0 && (byte == UInt8(ascii: ",") || byte == UInt8(ascii: "/") || isSpace(byte)):
                return index
            default:
                index += 1
            }
        }
        return index
    }
}
