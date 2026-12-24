import Foundation
import Testing
@testable import MacPulseCore

@Suite("Markdown outline")
struct MarkdownOutlineTests {
    @Test("Blocks and their markers")
    func blocks() {
        let text = "## Tiêu đề\n- a\n  - [x] b\n3. c\n> d\n---\n```\n# code\n```\n#không"
        let lines = MarkdownOutline.lines(of: text)
        #expect(lines.map(\.kind) == [
            .heading(2), .bullet, .todo(done: true), .numbered(3), .quote, .divider,
            .fence, .code, .fence, .paragraph,
        ])
        #expect(lines.map(\.marker.length) == [3, 2, 6, 3, 2, 3, 0, 0, 0, 0])
        #expect(lines[3].continuation == "4. ")
        #expect(MarkdownOutline.lines(of: "---\nname: a\n---\n").map(\.kind) == [.fence, .code, .fence, .paragraph])
    }

    @Test("Inline styles skip code")
    func inline() {
        let text = "**a** `**b**` [c](d) snake_case_name"
        let spans = MarkdownOutline.spans(of: text, in: NSRange(location: 0, length: text.utf16.count))
        #expect(spans.map(\.kind) == [.code, .link, .bold])
    }
}
