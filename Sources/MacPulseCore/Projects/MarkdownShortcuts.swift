import Foundation

/// The blocks the `/` menu offers, and the Markdown each one writes.
public enum NoteBlock: CaseIterable, Sendable {
    case text, heading1, heading2, heading3, todo, bullet, numbered, quote, divider, code, table, image

    public var title: String {
        switch self {
        case .text: "Văn bản"
        case .heading1: "Tiêu đề 1"
        case .heading2: "Tiêu đề 2"
        case .heading3: "Tiêu đề 3"
        case .todo: "Việc cần làm"
        case .bullet: "Danh sách"
        case .numbered: "Danh sách số"
        case .quote: "Trích dẫn"
        case .divider: "Đường kẻ"
        case .code: "Khối mã"
        case .table: "Bảng"
        case .image: "Hình ảnh"
        }
    }

    /// Other words that find it, for typing without Vietnamese accents.
    private var keywords: String {
        switch self {
        case .text: "text paragraph"
        case .heading1: "h1 heading"
        case .heading2: "h2 heading"
        case .heading3: "h3 heading"
        case .todo: "todo checklist checkbox"
        case .bullet: "bullet list"
        case .numbered: "numbered list"
        case .quote: "quote"
        case .divider: "divider line"
        case .code: "code"
        case .table: "table"
        case .image: "image picture photo anh"
        }
    }

    public var source: String {
        switch self {
        case .text, .image: ""
        case .heading1: "# "
        case .heading2: "## "
        case .heading3: "### "
        case .todo: "- [ ] "
        case .bullet: "- "
        case .numbered: "1. "
        case .quote: "> "
        case .divider: "---\n"
        case .code: "```\n\n```"
        case .table: "| Cột 1 | Cột 2 |\n| --- | --- |\n|  |  |"
        }
    }

    /// Where the caret goes, counted from the start of what was written.
    public var caret: Int {
        switch self {
        case .code: 4
        case .table: 2
        default: source.utf16.count
        }
    }

    public static func matching(_ query: String) -> [NoteBlock] {
        let fold = { (text: String) in
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .replacingOccurrences(of: "đ", with: "d")
        }
        let wanted = fold(query)
        return wanted.isEmpty ? allCases : allCases.filter { fold("\($0.title) \($0.keywords)").contains(wanted) }
    }
}

public enum MarkdownShortcuts {
    private static func line(of text: String, at location: Int) -> MarkdownLine? {
        MarkdownOutline.lines(of: text).last { $0.range.location <= location }
    }

    /// A `/query` being typed at the start of a line or of a list item. `range` is
    /// what a chosen block replaces, the old block's marker included.
    public static func slash(in text: String, caret: Int) -> (range: NSRange, query: String)? {
        let source = text as NSString
        guard caret <= source.length, let line = line(of: text, at: caret),
              line.kind != .code, line.kind != .fence, caret > line.contentStart,
              source.character(at: line.contentStart) == 47 else { return nil }
        let query = source.substring(with: NSRange(location: line.contentStart + 1, length: caret - line.contentStart - 1))
        guard query.count <= 20, !query.hasPrefix(" "), !query.contains("/") else { return nil }
        return (NSRange(location: line.marker.location, length: caret - line.marker.location), query)
    }

    /// The `[` to replace when `]` is typed right after it at the start of a line.
    public static func todoBracket(in text: String, at location: Int) -> NSRange? {
        let source = text as NSString
        guard location > 0, location <= source.length, let line = line(of: text, at: location),
              line.kind == .paragraph || line.kind == .bullet,
              location == line.contentStart + 1, source.character(at: location - 1) == 91 else { return nil }
        return NSRange(location: line.marker.location, length: location - line.marker.location)
    }
}
