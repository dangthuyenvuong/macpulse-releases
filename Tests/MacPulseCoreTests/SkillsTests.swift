import Foundation
import Testing
@testable import MacPulseCore

@Suite("Skill frontmatter")
struct SkillFrontmatterTests {
    @Test("Parses name and a folded description")
    func parsesFoldedDescription() {
        let text = """
        ---
        name: ui-ux-principles
        description: >
          Mandatory UI rules for every style,
          including web and mobile.
        ---

        # Body

        Hello.
        """

        let document = SkillDocument.parse(text)

        #expect(document.name == "ui-ux-principles")
        #expect(document.summary == "Mandatory UI rules for every style, including web and mobile.")
        #expect(document.body.hasPrefix("# Body"))
    }

    @Test("Parses quoted values and literal blocks")
    func parsesQuotedAndLiteral() {
        let text = """
        ---
        name: "quoted-skill"
        description: 'A quoted: description'
        notes: |
          line one
          line two
        ---
        body
        """

        let document = SkillDocument.parse(text)

        #expect(document.name == "quoted-skill")
        #expect(document.summary == "A quoted: description")
        #expect(document.frontmatter["notes"] == "line one\nline two")
        #expect(document.body == "body")
    }

    @Test("An indented --- inside a block scalar does not close frontmatter")
    func indentedDelimiterInBlockScalar() {
        let text = """
        ---
        name: test
        description: |
          line
          ---
          more
        ---
        body
        """

        let document = SkillDocument.parse(text)

        #expect(document.name == "test")
        #expect(document.frontmatter["description"] == "line\n---\nmore")
        #expect(document.body == "body")
    }

    @Test("Missing frontmatter keeps the whole text as body")
    func missingFrontmatter() {
        let document = SkillDocument.parse("# Just markdown\n")

        #expect(document.frontmatter.isEmpty)
        #expect(document.name == nil)
        #expect(document.body == "# Just markdown")
    }

    @Test("Compose round-trips name and description")
    func composeRoundTrips() {
        let text = SkillDocument.compose(
            name: "my-skill",
            description: "Helps with: things # and more",
            body: "# My skill\n"
        )
        let document = SkillDocument.parse(text)

        #expect(document.name == "my-skill")
        #expect(document.summary == "Helps with: things # and more")
        #expect(document.body == "# My skill")
    }
}

@Suite("Markdown blocks")
struct MarkdownBlockParserTests {
    @Test("Parses headings, lists, tasks, and code fences")
    func parsesCommonBlocks() {
        let markdown = """
        # Title

        Intro paragraph
        on two lines.

        - first item
          continued
        - [x] done task
        1. ordered

        ```swift
        # not a heading
        let x = 1
        ```
        """

        let blocks = MarkdownBlockParser.parse(markdown)

        #expect(blocks.contains(.heading(level: 1, text: "Title")))
        #expect(blocks.contains(.paragraph("Intro paragraph on two lines.")))
        #expect(blocks.contains(.listItem(indent: 0, marker: .bullet, text: "first item continued")))
        #expect(blocks.contains(.listItem(indent: 0, marker: .task(checked: true), text: "done task")))
        #expect(blocks.contains(.listItem(indent: 0, marker: .ordered(1), text: "ordered")))
        #expect(blocks.contains(.code(language: "swift", text: "# not a heading\nlet x = 1")))
    }

    @Test("Parses quotes, dividers, and tables")
    func parsesQuoteDividerTable() {
        let markdown = """
        > quoted line
        > second line

        ---

        | Name | Value |
        | --- | ---: |
        | one | 1 |
        | two | 2 |
        """

        let blocks = MarkdownBlockParser.parse(markdown)

        #expect(blocks.contains(.quote("quoted line\nsecond line")))
        #expect(blocks.contains(.divider))
        #expect(blocks.contains(.table(
            headers: ["Name", "Value"],
            rows: [["one", "1"], ["two", "2"]]
        )))
    }

    @Test("Unclosed code fence consumes the rest")
    func unclosedFence() {
        let blocks = MarkdownBlockParser.parse("```\nlet x = 1")

        #expect(blocks == [.code(language: nil, text: "let x = 1")])
    }
}

@Suite("Skill discovery")
struct SkillDiscoveryTests {
    @Test("Finds nested skills and skips hidden folders")
    func findsNestedSkills() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        try writeSkill(at: root.appending(path: "alpha"), name: "alpha")
        try writeSkill(at: root.appending(path: "nested/beta"), name: "beta")
        try writeSkill(at: root.appending(path: ".hidden/gamma"), name: "gamma")
        try writeSkill(at: root.appending(path: "node_modules/delta"), name: "delta")

        let catalog = SkillDiscovery.scan(providers: [
            SkillProviderDefinition(id: "test", name: "Test", roots: [
                SkillRootDefinition(url: root),
            ]),
        ])

        let skills = try #require(catalog.groups.first).skills
        #expect(skills.map(\.name).sorted() == ["alpha", "beta"])
        #expect(catalog.skillCount == 2)
    }

    @Test("Symlinked skills are marked as linked and deduplicated")
    func symlinkedSkill() throws {
        let root = try makeTempDirectory()
        let target = try makeTempDirectory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: target)
        }

        try writeSkill(at: target.appending(path: "real"), name: "real")
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "alias"),
            withDestinationURL: target.appending(path: "real")
        )

        let catalog = SkillDiscovery.scan(providers: [
            SkillProviderDefinition(id: "test", name: "Test", roots: [
                SkillRootDefinition(url: root),
            ]),
        ])

        let skill = try #require(catalog.allSkills.first)
        #expect(catalog.allSkills.count == 1)
        #expect(skill.name == "real")
        #expect(skill.isLinked)
        #expect(skill.id == target.appending(path: "real").resolvingSymlinksInPath().path)
    }

    @Test("Built-in roots are read-only")
    func builtInIsReadOnly() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeSkill(at: root.appending(path: "system-skill"), name: "system-skill")

        let catalog = SkillDiscovery.scan(providers: [
            SkillProviderDefinition(id: "test", name: "Test", roots: [
                SkillRootDefinition(url: root, kind: .builtIn),
            ]),
        ])

        let skill = try #require(catalog.allSkills.first)
        #expect(skill.isReadOnly)
        #expect(skill.rootKind == .builtIn)
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPulseSkills-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Detects a provider through its config file")
    func detectedThroughConfig() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let config = root.appendingPathComponent("settings.json")
        try "{}".write(to: config, atomically: true, encoding: .utf8)

        let catalog = SkillDiscovery.scan(providers: [
            SkillProviderDefinition(
                id: "test",
                name: "Test",
                roots: [SkillRootDefinition(url: root.appendingPathComponent("skills"))],
                configFiles: [ProviderConfigFile(title: "Settings", url: config)]
            ),
        ])

        #expect(catalog.groups.first?.isDetected == true)
        #expect(catalog.groups.first?.skills.isEmpty == true)
    }

    private func writeSkill(at directory: URL, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let content = """
        ---
        name: \(name)
        description: Skill \(name)
        ---

        # \(name)
        """
        try content.write(
            to: directory.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
    }
}

@Suite("Project discovery")
struct ProjectDiscoveryTests {
    @Test("Decodes encoded folder names and skips numeric ids")
    func encodedDirectories() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(
            at: root.appending(path: "Users-tester-Documents-app"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appending(path: "1794580442703"),
            withIntermediateDirectories: true
        )

        let entries = ProjectDiscovery.scan(sources: [.encodedDirectories(root)])

        #expect(entries.count == 1)
        #expect(entries.first?.path == "/Users/tester/Documents/app")
        #expect(entries.first?.name == "app")
    }

    @Test("Reads cwd from a Claude session file")
    func claudeProjects() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let project = root.appending(path: "-Users-tester-code")
        let code = root.appending(path: "code")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)
        let line = "{\"type\":\"user\",\"cwd\":\"\(code.path)\",\"sessionId\":\"x\"}"
        try (line + "\n").write(
            to: project.appending(path: "session.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let entries = ProjectDiscovery.scan(sources: [.claudeProjects(root)])

        #expect(entries.first?.path == code.path)
        #expect(entries.first?.name == "code")
        #expect(entries.first?.isApproximate == false)
    }

    @Test("Reads cwd from a Codex session_meta line")
    func codexSessions() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let day = root.appending(path: "2026/01/02")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let line = #"{"type":"session_meta","payload":{"cwd":"/Users/tester/gym"}}"#
        try (line + "\n").write(
            to: day.appending(path: "rollout.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let entries = ProjectDiscovery.scan(sources: [.codexSessions(root)])

        #expect(entries.first?.path == "/Users/tester/gym")
    }

    @Test("Reads Gemini project JSON files")
    func geminiProjects() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let json = """
        {"id":"x","name":"tika-english","projectResources":{"resources":[{"gitFolder":{"folderUri":"file:///Users/tester/tika-english"}}]}}
        """
        try json.write(
            to: root.appending(path: "project.json"),
            atomically: true,
            encoding: .utf8
        )

        let entries = ProjectDiscovery.scan(sources: [.geminiProjects(root)])

        #expect(entries.first?.name == "tika-english")
        #expect(entries.first?.path == "/Users/tester/tika-english")
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPulseProjects-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

@Suite("Provider config loader")
struct ProviderConfigLoaderTests {
    @Test("Loads text and reports the byte count")
    func loadsText() throws {
        let url = try write(Data("{\"a\": 1}".utf8))
        defer { try? FileManager.default.removeItem(at: url) }

        let document = try ProviderConfigLoader.load(at: url)

        #expect(document.text == "{\"a\": 1}")
        #expect(document.isTruncated == false)
        #expect(document.byteCount == 8)
    }

    @Test("Truncates files larger than the cap")
    func truncatesLargeFiles() throws {
        let data = Data(repeating: 97, count: ProviderConfigLoader.maxBytes + 10)
        let url = try write(data)
        defer { try? FileManager.default.removeItem(at: url) }

        let document = try ProviderConfigLoader.load(at: url)

        #expect(document.isTruncated)
        #expect(document.text.count == ProviderConfigLoader.maxBytes)
    }

    @Test("Rejects binary files")
    func rejectsBinary() throws {
        let url = try write(Data([0x7B, 0x00, 0x7D]))
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(throws: ProviderConfigLoader.LoadError.binaryFile) {
            try ProviderConfigLoader.load(at: url)
        }
    }

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPulseConfig-\(UUID().uuidString).txt")
        try data.write(to: url)
        return url
    }
}

@Suite("Skill provider registry")
struct SkillProviderRegistryTests {
    @Test("Respects config overrides and dedupes editable roots")
    func overridesAndDedupe() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let environment = [
            "XDG_CONFIG_HOME": "/tmp/cfg",
            "CLAUDE_CONFIG_DIR": "/tmp/claude",
        ]

        let providers = SkillProviderRegistry.providers(home: home, environment: environment)
        #expect(providers.first { $0.id == "claude-code" }?.roots
            .contains { $0.url.path == "/tmp/claude/skills" } == true)
        #expect(providers.first { $0.id == "opencode" }?.roots.first?.url.path
            == "/tmp/cfg/opencode/skills")

        let editableRoots = SkillProviderRegistry.editableRoots(home: home, environment: environment)
        #expect(Set(editableRoots.map { $0.root.url.path }).count == editableRoots.count)
    }
}

@Suite("Skill store")
struct SkillStoreTests {
    @Test("Rejects invalid slugs")
    func invalidSlugs() {
        #expect(SkillStore.slugError("") != nil)
        #expect(SkillStore.slugError(".hidden") != nil)
        #expect(SkillStore.slugError("Has Spaces") != nil)
        #expect(SkillStore.slugError("UPPER") != nil)
        #expect(SkillStore.slugError("valid-slug_1") == nil)
    }

    @Test("Creates a skill with frontmatter")
    func createsSkill() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let directory = try SkillStore().create(
            in: root,
            name: "new-skill",
            description: "Does a thing",
            body: "# New"
        )
        let document = try SkillDocumentLoader.load(at: directory.appendingPathComponent("SKILL.md"))

        #expect(document.name == "new-skill")
        #expect(document.summary == "Does a thing")
        #expect(document.body == "# New")
    }

    @Test("Refuses to overwrite an existing skill")
    func refusesDuplicate() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SkillStore()

        _ = try store.create(in: root, name: "dup", description: "", body: "")
        #expect(throws: SkillStoreError.self) {
            try store.create(in: root, name: "dup", description: "", body: "")
        }
    }

    @Test("Saves new content to SKILL.md")
    func savesSkill() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SkillStore()
        let directory = try store.create(in: root, name: "save-me", description: "", body: "old")
        let file = directory.appendingPathComponent("SKILL.md")

        try store.save(text: "---\nname: save-me\n---\n\nnew", to: file)

        let document = try SkillDocumentLoader.load(at: file)
        #expect(document.body == "new")
    }

    @Test("Deletes to trash through the injected handler")
    func deletesToTrash() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try SkillStore().create(in: root, name: "trash-me", description: "", body: "")
        let skill = makeSkill(directory: directory, isLinked: false, kind: .user)
        let store = SkillStore { url in
            let destination = url.deletingLastPathComponent().appendingPathComponent("Trashed")
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }

        let outcome = store.delete(skill)

        if case .trashed(let url) = outcome {
            #expect(url.lastPathComponent == "Trashed")
        } else {
            Issue.record("Expected trashed outcome, got \(outcome)")
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test("Removes only the link for symlinked skills")
    func removesOnlyLink() throws {
        let root = try makeTempDirectory()
        let target = try makeTempDirectory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: target)
        }
        let targetSkill = target.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: targetSkill, withIntermediateDirectories: true)
        try "---\nname: real\n---\n".write(
            to: targetSkill.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        let link = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: targetSkill)

        let outcome = SkillStore().delete(makeSkill(directory: link, isLinked: true, kind: .user))

        if case .removedLink = outcome {
            // expected
        } else {
            Issue.record("Expected removedLink outcome, got \(outcome)")
        }
        #expect(!FileManager.default.fileExists(atPath: link.path))
        #expect(FileManager.default.fileExists(atPath: targetSkill.appendingPathComponent("SKILL.md").path))
    }

    @Test("Blocks deletion of built-in skills")
    func blocksReadOnly() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try SkillStore().create(in: root, name: "system", description: "", body: "")
        let outcome = SkillStore().delete(makeSkill(directory: directory, isLinked: false, kind: .builtIn))

        if case .blocked = outcome {
            // expected
        } else {
            Issue.record("Expected blocked outcome, got \(outcome)")
        }
        #expect(FileManager.default.fileExists(atPath: directory.path))
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPulseSkills-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeSkill(directory: URL, isLinked: Bool, kind: SkillRootKind) -> Skill {
        Skill(
            id: directory.resolvingSymlinksInPath().path,
            name: directory.lastPathComponent,
            summary: nil,
            directory: directory,
            skillFile: directory.appendingPathComponent("SKILL.md"),
            rootURL: directory.deletingLastPathComponent(),
            providerID: "test",
            providerName: "Test",
            rootKind: kind,
            isLinked: isLinked,
            modifiedAt: nil
        )
    }
}
