import Foundation

public enum MarkdownListMarker: Hashable, Sendable {
    case bullet
    case ordered(Int)
    case task(checked: Bool)
}

public enum MarkdownBlock: Hashable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case listItem(indent: Int, marker: MarkdownListMarker, text: String)
    case code(language: String?, text: String)
    case quote(String)
    case divider
    case table(headers: [String], rows: [[String]])
}

/// A small, dependency-free markdown block parser tuned for SKILL.md files.
public enum MarkdownBlockParser {
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            if let fence = fenceMarker(trimmed) {
                index += 1
                var code: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence.marker) {
                        index += 1
                        break
                    }
                    code.append(lines[index])
                    index += 1
                }
                blocks.append(.code(language: fence.language, text: code.joined(separator: "\n")))
                continue
            }

            if let heading = heading(from: trimmed) {
                blocks.append(heading)
                index += 1
                continue
            }

            if isDivider(trimmed) {
                blocks.append(.divider)
                index += 1
                continue
            }

            if trimmed.contains("|"),
               index + 1 < lines.count,
               isTableSeparator(lines[index + 1]) {
                let headers = tableCells(lines[index])
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let row = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !row.isEmpty, row.contains("|") else { break }
                    rows.append(tableCells(lines[index]))
                    index += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }
                    var content = String(candidate.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    index += 1
                }
                blocks.append(.quote(quoteLines.joined(separator: "\n")))
                continue
            }

            if let item = listItem(from: line) {
                index += 1
                var text = item.text
                // Continuation lines: indented more than the marker, not a new block.
                while index < lines.count {
                    let next = lines[index]
                    let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                    guard !nextTrimmed.isEmpty else { break }
                    let indent = leadingSpaces(next)
                    guard indent >= item.indent + 2,
                          listItem(from: next) == nil,
                          !nextTrimmed.hasPrefix("```"),
                          !nextTrimmed.hasPrefix("~~~")
                    else { break }
                    text += " " + nextTrimmed
                    index += 1
                }
                blocks.append(.listItem(indent: item.indent, marker: item.marker, text: text))
                continue
            }

            var paragraph: [String] = []
            while index < lines.count {
                let candidate = lines[index]
                let candidateTrimmed = candidate.trimmingCharacters(in: .whitespaces)
                if candidateTrimmed.isEmpty { break }
                if !paragraph.isEmpty, startsBlock(candidateTrimmed, nextLine: index + 1 < lines.count ? lines[index + 1] : nil) {
                    break
                }
                paragraph.append(candidate)
                index += 1
            }

            if !paragraph.isEmpty {
                blocks.append(.paragraph(joinParagraph(paragraph)))
            } else {
                index += 1
            }
        }

        return blocks
    }

    // MARK: - Line classification

    private static func fenceMarker(_ trimmed: String) -> (marker: String, language: String?)? {
        for marker in ["```", "~~~"] where trimmed.hasPrefix(marker) {
            let info = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
            return (marker, info.isEmpty ? nil : info)
        }
        return nil
    }

    private static func heading(from trimmed: String) -> MarkdownBlock? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") {
            text.removeLast()
        }
        return .heading(level: hashes, text: text.trimmingCharacters(in: .whitespaces))
    }

    private static func isDivider(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let compact = trimmed.filter { $0 != " " }
        guard let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func listItem(from line: String) -> (indent: Int, marker: MarkdownListMarker, text: String)? {
        let spaces = leadingSpaces(line)
        let rest = line.dropFirst(spaces)

        guard let first = rest.first else { return nil }

        if "-*+".contains(first) {
            let after = rest.dropFirst()
            guard after.first == " " else { return nil }
            var text = after.trimmingCharacters(in: .whitespaces)
            var marker = MarkdownListMarker.bullet
            if let task = taskMarker(text) {
                marker = .task(checked: task.checked)
                text = task.text
            }
            return (spaces, marker, text)
        }

        let digits = rest.prefix { $0.isNumber }
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        let afterDigits = rest.dropFirst(digits.count)
        guard let punctuation = afterDigits.first, punctuation == "." || punctuation == ")" else {
            return nil
        }
        let after = afterDigits.dropFirst()
        guard after.first == " " else { return nil }
        let text = after.trimmingCharacters(in: .whitespaces)
        return (spaces, .ordered(number), text)
    }

    private static func taskMarker(_ text: String) -> (checked: Bool, text: String)? {
        guard text.count >= 3, text.hasPrefix("[") else { return nil }
        let chars = Array(text)
        guard chars[2] == "]" else { return nil }
        guard chars[1] == " " || chars[1].lowercased() == "x" else { return nil }
        let rest = String(chars.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        return (chars[1].lowercased() == "x", rest)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-"), trimmed.contains("|") else { return false }
        let cells = tableCells(trimmed)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let value = cell.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return false }
            let core = value.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }
    }

    private static func tableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func startsBlock(_ trimmed: String, nextLine: String?) -> Bool {
        if heading(from: trimmed) != nil { return true }
        if isDivider(trimmed) { return true }
        if fenceMarker(trimmed) != nil { return true }
        if trimmed.hasPrefix(">") { return true }
        if listItem(from: trimmed) != nil { return true }
        if trimmed.contains("|"), let nextLine, isTableSeparator(nextLine) { return true }
        return false
    }

    private static func joinParagraph(_ lines: [String]) -> String {
        var result = ""
        for line in lines {
            let hardBreak = line.hasSuffix("  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if result.isEmpty {
                result = trimmed
            } else {
                result += hardBreak ? "\n" : " "
                result += trimmed
            }
        }
        return result
    }

    private static func leadingSpaces(_ line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " {
                count += 1
            } else if character == "\t" {
                count += 4
            } else {
                break
            }
        }
        return count
    }
}
