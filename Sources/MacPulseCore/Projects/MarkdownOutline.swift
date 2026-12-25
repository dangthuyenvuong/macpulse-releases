import Foundation

/// One line of Markdown, with where its markers are, so an editor can style the
/// source in place without ever rewriting it. Ranges are in UTF-16 units.
public struct MarkdownLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case paragraph, bullet, quote, divider, fence, code, table
        case heading(Int)
        case numbered(Int)
        case todo(done: Bool)
        /// A line holding only `![name](path)`.
        case image(String)
    }

    public let kind: Kind
    /// The line without its newline.
    public let range: NSRange
    /// The block marker, such as `## ` or `- [ ] `, without the indentation.
    public let marker: NSRange

    public var contentStart: Int { NSMaxRange(marker) }
    public var hasContent: Bool { contentStart < NSMaxRange(range) }

    /// What Return puts on the next line; nil when the block does not continue.
    public var continuation: String? {
        switch kind {
        case .bullet: "- "
        case .todo: "- [ ] "
        case .numbered(let number): "\(number + 1). "
        case .quote: "> "
        default: nil
        }
    }
}

public struct MarkdownSpan: Equatable, Sendable {
    public enum Kind: Sendable { case bold, italic, code, strike, link }

    public let kind: Kind
    public let content: NSRange
    /// The punctuation around the content.
    public let markers: [NSRange]
}

public enum MarkdownOutline {
    public static func lines(of text: String) -> [MarkdownLine] {
        let source = text as NSString
        var result: [MarkdownLine] = []
        var isFenced = false
        // Front matter, as in SKILL.md, is shown as it is written.
        var isFrontMatter = false
        var start = 0

        while start <= source.length {
            var end = start
            while end < source.length, source.character(at: end) != 10 { end += 1 }
            let line = source.substring(with: NSRange(location: start, length: end - start))
            let indent = line.prefix { $0 == " " || $0 == "\t" }.utf16.count
            let body = line.trimmingCharacters(in: .whitespacesAndNewlines)

            var kind = MarkdownLine.Kind.paragraph
            var length = 0
            if start == 0, line == "---" {
                isFrontMatter = true
                kind = .fence
            } else if isFrontMatter {
                isFrontMatter = body != "---"
                kind = isFrontMatter ? .code : .fence
            } else if body.hasPrefix("```") {
                isFenced.toggle()
                kind = .fence
            } else if isFenced {
                kind = .code
            } else {
                (kind, length) = block(body: body, rest: String(line.dropFirst(indent)))
            }

            result.append(MarkdownLine(
                kind: kind,
                range: NSRange(location: start, length: end - start),
                marker: NSRange(location: start + indent, length: length)
            ))
            start = end + 1
        }
        return result
    }

    private static func block(body: String, rest: String) -> (MarkdownLine.Kind, Int) {
        if body.count >= 3, ["-", "*", "_"].contains(where: { body.allSatisfy(Set($0).contains) }) {
            return (.divider, rest.utf16.count)
        }
        if body.hasPrefix("|") { return (.table, 0) }
        if body.hasPrefix("!["), body.hasSuffix(")"), let middle = body.range(of: "](") {
            let path = body[middle.upperBound...].dropLast()
            if !path.isEmpty, !path.contains(where: { "()".contains($0) || $0.isWhitespace }) {
                return (.image(String(path)), 0)
            }
        }
        let hashes = rest.prefix { $0 == "#" }.count
        if (1...6).contains(hashes), rest.dropFirst(hashes).hasPrefix(" ") {
            return (.heading(hashes), hashes + 1)
        }
        for bullet in ["- ", "* ", "+ "] where rest.hasPrefix(bullet) {
            let after = rest.dropFirst(2)
            for (box, done) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where after.hasPrefix(box) {
                return (.todo(done: done), 6)
            }
            return (.bullet, 2)
        }
        if rest.hasPrefix("> ") { return (.quote, 2) }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        if (1...6).contains(digits.count), rest.dropFirst(digits.count).hasPrefix(". "),
           let number = Int(digits) {
            return (.numbered(number), digits.count + 2)
        }
        return (.paragraph, 0)
    }

    // MARK: - Inline styles

    /// Code first, so punctuation inside it is left alone.
    private static let patterns: [(MarkdownSpan.Kind, String)] = [
        (.code, "(`)([^`\\n]+)(`)"),
        (.link, "(\\[)([^\\]\\n]+)(\\]\\([^)\\n]*\\))"),
        (.bold, "(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)(\\1)"),
        (.strike, "(~~)(?=\\S)(.+?)(?<=\\S)(~~)"),
        (.italic, "(?<![*\\w])(\\*)(?=[^\\s*])([^*\\n]+?)(?<=[^\\s*])(\\*)(?![*\\w])"),
        (.italic, "(?<!\\w)(_)(?=[^\\s_])([^_\\n]+?)(?<=[^\\s_])(_)(?!\\w)"),
    ]

    private static let expressions = patterns.compactMap { kind, pattern in
        (try? NSRegularExpression(pattern: pattern)).map { (kind, $0) }
    }

    /// Inline styles within one line's content.
    public static func spans(of text: String, in range: NSRange) -> [MarkdownSpan] {
        var result: [MarkdownSpan] = []
        var code: [NSRange] = []
        for (kind, expression) in expressions {
            for match in expression.matches(in: text, range: range) {
                let whole = match.range
                guard !code.contains(where: { NSIntersectionRange($0, whole).length > 0 }) else { continue }
                if kind == .code { code.append(whole) }
                result.append(MarkdownSpan(
                    kind: kind, content: match.range(at: 2),
                    markers: [match.range(at: 1), match.range(at: 3)]
                ))
            }
        }
        return result
    }
}
