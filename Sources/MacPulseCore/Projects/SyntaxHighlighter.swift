import Foundation

public enum SyntaxKind: Sendable {
    case comment, string, number, keyword, type, function, property, tag, attribute, heading
}

/// A colored stretch of text, in UTF-16 units as AppKit counts them.
public struct SyntaxToken: Equatable, Sendable {
    public let range: NSRange
    public let kind: SyntaxKind
}

/// What the scanner needs to know about a language. It is a tokenizer, not a
/// parser: one pass over the text, no dependencies and nothing kept but tokens.
public struct SyntaxLanguage: Sendable {
    enum Mode: Sendable { case code, markup, markdown }
    /// How a name that labels a value is written.
    enum Keys: Sendable { case none, json, yaml, assignment, css }

    public let name: String
    var mode = Mode.code
    var keywords: Set<String> = []
    var ignoresCase = false
    var lineComments: [String] = []
    var blockComment: (open: String, close: String)?
    var quotes = "\"'"
    var tripleQuotes = false
    var keys = Keys.none
    /// Capitalized words are types.
    var hasTypes = false
    var hasAnnotations = false
    var hasDollarVariables = false

    /// Nil for a file that is shown as plain text.
    public static func of(fileName: String) -> SyntaxLanguage? {
        let name = fileName.lowercased()
        switch name {
        case "dockerfile": return .dockerfile
        case "makefile", "gnumakefile": return .makefile
        case "podfile", "gemfile", "rakefile", "fastfile": return .ruby
        case ".gitignore", ".dockerignore", ".npmrc", ".editorconfig": return .config
        case ".zshrc", ".zprofile", ".bashrc", ".bash_profile", ".profile": return .shell
        default: break
        }
        if name == ".env" || name.hasPrefix(".env.") { return .config }
        switch (name as NSString).pathExtension {
        case "swift": return .swift
        case "dart": return .dart
        case "js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts": return .javascript
        case "json", "jsonc", "json5", "arb": return .json
        case "lock" where name != "podfile.lock": return .json
        case "yaml", "yml": return .yaml
        case "toml", "ini", "cfg", "conf", "properties", "xcconfig", "env": return .config
        case "html", "htm", "xml", "svg", "plist", "vue", "svelte", "xib", "storyboard", "entitlements":
            return .markup
        case "css", "scss", "sass", "less": return .css
        case "py", "pyi": return .python
        case "sh", "bash", "zsh", "command": return .shell
        case "go": return .go
        case "rs": return .rust
        case "java", "gradle", "groovy": return .java
        case "kt", "kts": return .kotlin
        case "c", "h", "cpp", "cc", "cxx", "hpp", "m", "mm": return .c
        case "cs": return .csharp
        case "php": return .php
        case "rb": return .ruby
        case "sql", "prisma": return .sql
        case "md", "markdown", "mdx": return .markdown
        default: return nil
        }
    }

    public static func isMarkdown(_ path: String) -> Bool {
        of(fileName: (path as NSString).lastPathComponent)?.mode == .markdown
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.split(separator: " ").map(String.init))
    }

    private static func cFamily(_ name: String, _ keywords: String) -> SyntaxLanguage {
        SyntaxLanguage(
            name: name, keywords: words(keywords), lineComments: ["//"],
            blockComment: ("/*", "*/"), hasTypes: true, hasAnnotations: true
        )
    }

    static let swift: SyntaxLanguage = {
        var language = cFamily("Swift", "actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate for func guard if import in init inout internal is let mutating nil nonisolated open operator private protocol public repeat rethrows return self Self some static struct subscript super switch throw throws true try typealias var where while weak lazy override final")
        language.quotes = "\""
        language.tripleQuotes = true
        return language
    }()

    static let dart: SyntaxLanguage = {
        var language = cFamily("Dart", "abstract as assert async await base break case catch class const continue covariant default deferred do dynamic else enum export extends extension external factory false final finally for get hide if implements import in interface is late library mixin new null on operator part required rethrow return sealed set show static super switch sync this throw true try typedef var void when while with yield")
        language.tripleQuotes = true
        return language
    }()

    static let javascript: SyntaxLanguage = {
        var language = cFamily("JavaScript / TypeScript", "abstract any as async await boolean break case catch class const continue debugger declare default delete do else enum export extends false finally for from function get if implements import in infer instanceof interface is keyof let namespace never new null number of private protected public readonly return satisfies set static string super switch symbol this throw true try type typeof undefined unknown var void while with yield")
        language.quotes = "\"'`"
        return language
    }()

    static let go = {
        var language = cFamily("Go", "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var true false nil string int int64 int32 bool byte rune error float64 uint")
        language.quotes = "\"'`"
        return language
    }()

    static let rust = {
        var language = cFamily("Rust", "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while")
        // An apostrophe is more often a lifetime than a character.
        language.quotes = "\""
        return language
    }()

    static let java = cFamily("Java", "abstract assert boolean break byte case catch char class const continue default def do double else enum extends false final finally float for if implements import instanceof int interface long native new null package private protected public record return short static super switch synchronized this throw throws transient true try var void volatile while")

    static let kotlin: SyntaxLanguage = {
        var language = cFamily("Kotlin", "as break by catch class companion const continue data do else enum false final finally for fun if import in init interface internal is lateinit null object open override package private protected public return sealed super suspend this throw true try typealias val var when where while")
        language.tripleQuotes = true
        return language
    }()

    static let c = cFamily("C / C++ / Objective-C", "auto bool break case catch char class const constexpr continue default define delete do double else enum extern false float for goto if include inline int long namespace new nil nullptr private protected public register return self short signed sizeof static struct switch template this throw true try typedef typename union unsigned using virtual void volatile while BOOL YES NO id")

    static let csharp = cFamily("C#", "abstract as async await base bool break byte case catch char class const continue decimal default delegate do double else enum event false finally float for foreach get if in int interface internal is lock long namespace new null object out override params private protected public readonly record ref return sealed set short static string struct switch this throw true try typeof using var virtual void while")

    static let php: SyntaxLanguage = {
        var language = cFamily("PHP", "abstract and array as break case catch class clone const continue declare default do echo else elseif empty extends false final finally fn for foreach function global if implements include instanceof interface isset list match namespace new null or print private protected public readonly require return static switch throw trait true try unset use var while yield")
        language.lineComments = ["//", "#"]
        language.hasDollarVariables = true
        return language
    }()

    static let css = SyntaxLanguage(
        name: "CSS", lineComments: [], blockComment: ("/*", "*/"), keys: .css, hasAnnotations: true
    )

    static let json = SyntaxLanguage(
        name: "JSON", keywords: words("true false null"), lineComments: ["//"],
        blockComment: ("/*", "*/"), quotes: "\"", keys: .json
    )

    static let yaml = SyntaxLanguage(
        name: "YAML", keywords: words("true false null yes no on off"),
        lineComments: ["#"], keys: .yaml
    )

    static let config = SyntaxLanguage(
        name: "Config", keywords: words("true false"), lineComments: ["#", ";"], keys: .assignment
    )

    static let python = SyntaxLanguage(
        name: "Python",
        keywords: words("False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return self try while with yield"),
        lineComments: ["#"], tripleQuotes: true, hasTypes: true, hasAnnotations: true
    )

    static let ruby = SyntaxLanguage(
        name: "Ruby",
        keywords: words("alias and begin break case class def defined do else elsif end ensure false for if in module next nil not or redo require rescue retry return self super then true undef unless until when while yield"),
        lineComments: ["#"], hasTypes: true
    )

    static let shell = SyntaxLanguage(
        name: "Shell",
        keywords: words("if then else elif fi for while until do done case esac in function return export local readonly set unset source cd echo exit"),
        lineComments: ["#"], quotes: "\"'`", hasDollarVariables: true
    )

    static let dockerfile = SyntaxLanguage(
        name: "Dockerfile",
        keywords: words("from as run cmd label expose env add copy entrypoint volume user workdir arg onbuild stopsignal healthcheck shell"),
        ignoresCase: true, lineComments: ["#"], hasDollarVariables: true
    )

    static let makefile = SyntaxLanguage(
        name: "Makefile",
        keywords: words("ifeq ifneq ifdef ifndef else endif include define endef export"),
        lineComments: ["#"], keys: .assignment, hasDollarVariables: true
    )

    static let sql = SyntaxLanguage(
        name: "SQL",
        keywords: words("add all alter and as asc begin between by case check column commit constraint create cross database default delete desc distinct drop else end enum exists foreign from full function generator group having if in index inner insert into is join key left like limit model not null offset on or order outer primary references returning right rollback select set table then to trigger union unique update values view when where with datasource"),
        ignoresCase: true, lineComments: ["--", "//"], blockComment: ("/*", "*/")
    )

    static let markup = SyntaxLanguage(name: "HTML / XML", mode: .markup)
    static let markdown = SyntaxLanguage(name: "Markdown", mode: .markdown)
}

public enum SyntaxHighlighter {
    /// Tokens in the order they appear; they never overlap.
    public static func tokens(in text: String, language: SyntaxLanguage) -> [SyntaxToken] {
        var scanner = Scanner(units: Array(text.utf16), language: language)
        switch language.mode {
        case .code: scanner.code()
        case .markup: scanner.markup()
        case .markdown: scanner.markdown()
        }
        return scanner.tokens
    }
}

private struct Scanner {
    let units: [UInt16]
    let language: SyntaxLanguage
    var tokens: [SyntaxToken] = []
    var index = 0

    init(units: [UInt16], language: SyntaxLanguage) {
        self.units = units
        self.language = language
    }

    // MARK: - Characters

    private func unit(_ offset: Int) -> UInt16 {
        offset >= 0 && offset < units.count ? units[offset] : 0
    }

    private func matches(_ text: String, at offset: Int) -> Bool {
        var position = offset
        for expected in text.utf16 {
            guard unit(position) == expected else { return false }
            position += 1
        }
        return true
    }

    private static func ascii(_ character: Character) -> UInt16 {
        UInt16(character.asciiValue ?? 0)
    }

    private func `is`(_ offset: Int, _ character: Character) -> Bool {
        unit(offset) == Self.ascii(character)
    }

    private func isDigit(_ value: UInt16) -> Bool { value >= 48 && value <= 57 }

    private func isUppercase(_ value: UInt16) -> Bool { value >= 65 && value <= 90 }

    /// Letters beyond ASCII, such as Vietnamese ones, count as letters.
    private func isLetter(_ value: UInt16) -> Bool {
        isUppercase(value) || (value >= 97 && value <= 122) || value == 95 || value > 127
    }

    private func isSpace(_ value: UInt16) -> Bool { value == 32 || value == 9 || value == 13 }

    private func isNewline(_ value: UInt16) -> Bool { value == 10 }

    private func lineEnd(from offset: Int) -> Int {
        var position = offset
        while position < units.count, !isNewline(units[position]) { position += 1 }
        return position
    }

    private func afterSpaces(_ offset: Int) -> Int {
        var position = offset
        while isSpace(unit(position)) { position += 1 }
        return position
    }

    private func startsLine(_ offset: Int) -> Bool {
        var position = offset - 1
        while position >= 0, isSpace(units[position]) || units[position] == Self.ascii("-") {
            position -= 1
        }
        return position < 0 || isNewline(units[position])
    }

    private mutating func add(_ start: Int, _ end: Int, _ kind: SyntaxKind) {
        let end = min(end, units.count)
        if end > start {
            tokens.append(SyntaxToken(range: NSRange(location: start, length: end - start), kind: kind))
        }
    }

    /// The offset just past `close`, or the end of the text.
    private func past(_ close: String, from offset: Int) -> Int {
        var position = offset
        while position < units.count, !matches(close, at: position) { position += 1 }
        return position + close.utf16.count
    }

    /// The offset past the closing quote. Only backquotes may span lines, so a
    /// stray quote colors no more than its own line.
    private func pastQuote(_ quote: UInt16, from offset: Int) -> Int {
        var position = offset + 1
        while position < units.count {
            let value = units[position]
            if value == Self.ascii("\\") { position += 2; continue }
            if value == quote { return position + 1 }
            if isNewline(value), quote != Self.ascii("`") { return position }
            position += 1
        }
        return units.count
    }

    // MARK: - Code

    mutating func code() {
        var braces = 0
        while index < units.count {
            let start = index
            let value = units[index]

            if let block = language.blockComment, matches(block.open, at: index) {
                index = past(block.close, from: index + block.open.utf16.count)
                add(start, index, .comment)
            } else if language.lineComments.contains(where: { startsComment($0, at: start) }) {
                index = lineEnd(from: index)
                add(start, index, .comment)
            } else if language.tripleQuotes, matches("\"\"\"", at: index) || matches("'''", at: index) {
                let close = value == Self.ascii("\"") ? "\"\"\"" : "'''"
                index = past(close, from: index + 3)
                add(start, index, .string)
            } else if language.quotes.utf16.contains(value) {
                index = pastQuote(value, from: index)
                let isKey = language.keys == .json && self.is(afterSpaces(index), ":")
                add(start, index, isKey ? .property : .string)
            } else if isDigit(value) {
                while isDigit(unit(index)) || isLetter(unit(index)) || self.is(index, ".") { index += 1 }
                add(start, index, .number)
            } else if language.hasAnnotations, self.is(index, "@"), isLetter(unit(index + 1)) {
                index += 1
                while isLetter(unit(index)) || isDigit(unit(index)) { index += 1 }
                add(start, index, .attribute)
            } else if language.hasDollarVariables, self.is(index, "$") {
                index += 1
                if self.is(index, "{") || self.is(index, "(") {
                    index += 1
                } else {
                    while isLetter(unit(index)) || isDigit(unit(index)) { index += 1 }
                    add(start, index, .property)
                }
            } else if isLetter(value) {
                word(start, braces: braces)
            } else if language.keys == .assignment, self.is(index, "["), startsLine(index) {
                index = lineEnd(from: index)
                add(start, index, .heading)
            } else {
                if self.is(index, "{") { braces += 1 }
                if self.is(index, "}") { braces -= 1 }
                index += 1
            }
        }
    }

    private func startsComment(_ marker: String, at offset: Int) -> Bool {
        guard matches(marker, at: offset) else { return false }
        // `$#`, `a#b` and `;` inside a value are not comments.
        if marker == "#" || marker == ";" {
            return offset == 0 || isSpace(units[offset - 1]) || isNewline(units[offset - 1])
        }
        return true
    }

    private mutating func word(_ start: Int, braces: Int) {
        let joinsDashes = language.keys != .none
        while isLetter(unit(index)) || isDigit(unit(index))
            || joinsDashes && (self.is(index, "-") || language.keys != .css && self.is(index, ".")) {
            index += 1
        }
        let next = afterSpaces(index)
        switch language.keys {
        case .yaml where startsLine(start) && self.is(next, ":"):
            return add(start, index, .property)
        case .assignment where startsLine(start) && (self.is(next, "=") || self.is(next, ":")):
            return add(start, index, .property)
        case .css where self.is(next, ":") && braces > 0:
            return add(start, index, .property)
        case .css where self.is(start - 1, ".") || self.is(start - 1, "#") || braces == 0:
            return add(start, index, .tag)
        default:
            break
        }

        var text = String(decoding: units[start..<index], as: UTF16.self)
        if language.ignoresCase { text = text.lowercased() }
        if language.keywords.contains(text) {
            add(start, index, .keyword)
        } else if language.hasTypes, isUppercase(units[start]) {
            add(start, index, .type)
        } else if self.is(index, "(") {
            add(start, index, .function)
        }
    }

    // MARK: - Markup

    mutating func markup() {
        while index < units.count {
            if matches("<!--", at: index) {
                let start = index
                index = past("-->", from: index + 4)
                add(start, index, .comment)
            } else if self.is(index, "<"),
                      isLetter(unit(index + 1)) || self.is(index + 1, "/")
                        || self.is(index + 1, "!") || self.is(index + 1, "?") {
                tag()
            } else {
                index += 1
            }
        }
    }

    private mutating func tag() {
        var start = index
        index += 2
        while isName(unit(index)) { index += 1 }
        add(start, index, .tag)
        while index < units.count {
            start = index
            if self.is(index, ">") {
                index += 1
                return add(start, index, .tag)
            } else if self.is(index, "<") {
                return
            } else if self.is(index, "\"") || self.is(index, "'") {
                index = past(self.is(index, "\"") ? "\"" : "'", from: index + 1)
                add(start, index, .string)
            } else if isName(unit(index)) {
                while isName(unit(index)) { index += 1 }
                add(start, index, .attribute)
            } else {
                index += 1
            }
        }
    }

    private func isName(_ value: UInt16) -> Bool {
        isLetter(value) || isDigit(value) || value == Self.ascii("-") || value == Self.ascii(":")
    }

    // MARK: - Markdown

    mutating func markdown() {
        var isFenced = false
        while index < units.count {
            let start = index
            let end = lineEnd(from: index)
            let first = afterSpaces(start)
            if matches("```", at: first) {
                isFenced.toggle()
                add(start, end, .string)
            } else if isFenced {
                add(start, end, .string)
            } else if self.is(first, "#") {
                add(start, end, .heading)
            } else if self.is(first, ">") {
                add(start, end, .comment)
            } else {
                if (self.is(first, "-") || self.is(first, "*") || self.is(first, "+")), isSpace(unit(first + 1)) {
                    add(first, first + 1, .keyword)
                }
                inline(until: end)
            }
            index = end + 1
        }
    }

    /// Code spans and link addresses within one line.
    private mutating func inline(until end: Int) {
        var position = index
        while position < end {
            let close: Character? = self.is(position, "`") ? "`" : matches("](", at: position) ? ")" : nil
            guard let close else { position += 1; continue }
            let from = close == "`" ? position : position + 2
            var to = position + (close == "`" ? 1 : 2)
            while to < end, !self.is(to, close) { to += 1 }
            if to < end {
                add(from, close == "`" ? to + 1 : to, close == "`" ? .string : .property)
            }
            position = to + 1
        }
    }
}
