import Foundation
import Testing
@testable import MacPulseCore

@Suite("Syntax highlighting")
struct SyntaxTests {
    private func colored(_ text: String, as file: String) throws -> [String] {
        let language = try #require(SyntaxLanguage.of(fileName: file))
        return SyntaxHighlighter.tokens(in: text, language: language).map {
            "\($0.kind) \((text as NSString).substring(with: $0.range))"
        }
    }

    @Test("Code: keywords, types, strings, numbers and comments")
    func code() throws {
        #expect(try colored(#"let a: Int = f("x // y", 42) // hết"#, as: "a.swift") == [
            "keyword let", "type Int", "function f", #"string "x // y""#, "number 42", "comment // hết",
        ])
    }

    @Test("Keys of JSON, YAML and env files")
    func keys() throws {
        #expect(try colored(#"{"a": "b", "c": true}"#, as: "a.json") == [
            #"property "a""#, #"string "b""#, #"property "c""#, "keyword true",
        ])
        #expect(try colored("name: app # x", as: "a.yml") == ["property name", "comment # x"])
        #expect(try colored("PORT=3000", as: ".env") == ["property PORT", "number 3000"])
    }

    @Test("Markup and Markdown")
    func documents() throws {
        #expect(try colored(#"<a href="x">hi</a>"#, as: "a.html") == [
            "tag <a", "attribute href", #"string "x""#, "tag >", "tag </a", "tag >",
        ])
        #expect(try colored("# Tiêu đề\n- `x` [a](u)", as: "a.md") == [
            "heading # Tiêu đề", "keyword -", "string `x`", "property u",
        ])
    }

    @Test("Unfinished constructs end inside the text")
    func unfinished() throws {
        for (file, text) in [("a.swift", "\"abc\\"), ("a.c", "/* x"), ("a.html", "<a b=\"c"), ("a.md", "`x")] {
            let language = try #require(SyntaxLanguage.of(fileName: file))
            for token in SyntaxHighlighter.tokens(in: text, language: language) {
                #expect(NSMaxRange(token.range) <= text.utf16.count)
            }
        }
        #expect(SyntaxLanguage.of(fileName: "notes.txt") == nil)
        #expect(FilePreview.isPreviewable(fileName: "A.PNG"))
        #expect(!FilePreview.isPreviewable(fileName: "a.swift"))
    }
}
