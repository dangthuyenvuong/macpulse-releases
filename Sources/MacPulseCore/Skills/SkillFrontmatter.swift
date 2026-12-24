import Foundation

/// A parsed `SKILL.md`: optional YAML frontmatter plus the markdown body.
public struct SkillDocument: Hashable, Sendable {
    public let frontmatter: [String: String]
    public let body: String
    public let raw: String
    public let isTruncated: Bool

    public init(
        frontmatter: [String: String],
        body: String,
        raw: String,
        isTruncated: Bool = false
    ) {
        self.frontmatter = frontmatter
        self.body = body
        self.raw = raw
        self.isTruncated = isTruncated
    }

    public var name: String? { frontmatter["name"]?.nilIfBlank }
    public var summary: String? { frontmatter["description"]?.nilIfBlank }

    public static func parse(_ text: String, isTruncated: Bool = false) -> SkillDocument {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let closingIndex = lines.indices.dropFirst().first(where: { index in
                  let raw = lines[index]
                  guard raw.first != " ", raw.first != "\t" else { return false }
                  let line = raw.trimmingCharacters(in: .whitespaces)
                  return line == "---" || line == "..."
              })
        else {
            return SkillDocument(
                frontmatter: [:],
                body: normalized.trimmingCharacters(in: .newlines),
                raw: normalized,
                isTruncated: isTruncated
            )
        }

        let frontmatter = parseFields(Array(lines[1..<closingIndex]))
        let body = lines[(closingIndex + 1)...]
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)

        return SkillDocument(
            frontmatter: frontmatter,
            body: body,
            raw: normalized,
            isTruncated: isTruncated
        )
    }

    /// Serializes a document with a stable frontmatter block.
    public static func compose(name: String, description: String, body: String) -> String {
        var lines = ["---", "name: \(yamlScalar(name))"]
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDescription.isEmpty {
            lines.append("description: \(yamlScalar(trimmedDescription))")
        }
        lines.append("---")
        lines.append("")
        lines.append(body.trimmingCharacters(in: .newlines))
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func yamlScalar(_ value: String) -> String {
        let singleLine = value
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let needsQuotes = singleLine.isEmpty
            || singleLine.contains(": ")
            || singleLine.contains(" #")
            || singleLine.hasPrefix("#")
            || singleLine.hasPrefix("-")
            || singleLine.hasPrefix("?")
            || singleLine.hasPrefix("[")
            || singleLine.hasPrefix("{")
            || singleLine.hasPrefix(">")
            || singleLine.hasPrefix("|")
            || singleLine.hasPrefix("&")
            || singleLine.hasPrefix("*")
            || singleLine.hasPrefix("!")
            || singleLine.hasPrefix("@")
            || singleLine.hasPrefix("`")
            || singleLine.hasPrefix("\"")
            || singleLine.hasPrefix("'")
            || singleLine.hasSuffix(":")

        guard needsQuotes else { return singleLine }

        let escaped = singleLine
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func parseFields(_ lines: [String]) -> [String: String] {
        var fields: [String: String] = [:]
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                index += 1
                continue
            }

            guard let colon = line.firstIndex(of: ":") else {
                index += 1
                continue
            }

            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)

            if value.hasPrefix(">") || value.hasPrefix("|") {
                let folded = value.hasPrefix(">")
                var block: [String] = []
                index += 1
                while index < lines.count {
                    let next = lines[index]
                    if next.hasPrefix(" ") || next.hasPrefix("\t")
                        || next.trimmingCharacters(in: .whitespaces).isEmpty {
                        block.append(next)
                        index += 1
                    } else {
                        break
                    }
                }
                fields[key] = parseBlockScalar(block, folded: folded)
                continue
            }

            index += 1

            // Plain scalars can continue on indented lines.
            while index < lines.count,
                  lines[index].hasPrefix(" ") || lines[index].hasPrefix("\t") {
                value += " " + lines[index].trimmingCharacters(in: .whitespaces)
                index += 1
            }

            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\""))
                || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
                if value.hasPrefix("\\") || line.contains("\\") {
                    value = value
                        .replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                        .replacingOccurrences(of: "\\n", with: "\n")
                }
            } else if let comment = value.range(of: " #") {
                value = String(value[..<comment.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
            }

            fields[key] = value
        }

        return fields
    }

    private static func parseBlockScalar(_ lines: [String], folded: Bool) -> String {
        var lines = lines
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }

        let indents = lines
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { line in line.prefix { $0 == " " || $0 == "\t" }.count }
        let indent = indents.min() ?? 0

        let stripped = lines.map { line -> String in
            guard line.count >= indent else {
                return line.trimmingCharacters(in: .whitespaces)
            }
            return String(line.dropFirst(indent))
        }

        guard folded else {
            return stripped.joined(separator: "\n")
        }

        var paragraphs: [String] = []
        var current: [String] = []
        for line in stripped {
            if line.isEmpty {
                if !current.isEmpty {
                    paragraphs.append(current.joined(separator: " "))
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            paragraphs.append(current.joined(separator: " "))
        }
        return paragraphs.joined(separator: "\n")
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
