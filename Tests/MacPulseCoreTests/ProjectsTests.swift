import Foundation
import Testing
@testable import MacPulseCore

private func makeFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("macpulse-projects-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Project list")
struct DevProjectListTests {
    @Test("Saved projects survive a reload and removal keeps the folder")
    func persistence() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DevProjectStore(fileURL: root.appendingPathComponent("data/projects.json"))
        #expect(try store.load() == DevProjectList())

        var list = DevProjectList()
        list.add(root)
        try store.save(list)
        #expect(try store.load() == list)

        list.remove(list.projects[0].id)
        try store.save(list)
        #expect(try store.load().projects.isEmpty)
        #expect(try store.load().closedProjects.map(\.path) == [root.standardizedFileURL.path])
        #expect(FileManager.default.fileExists(atPath: root.path))
    }

    @Test("Adding the same folder selects it, and removal selects a neighbour")
    func selection() {
        var list = DevProjectList()
        for path in ["/tmp/a", "/tmp/b", "/tmp/c"] {
            list.add(URL(fileURLWithPath: path))
        }
        list.add(URL(fileURLWithPath: "/tmp/a/"))
        #expect(list.projects.count == 3)
        #expect(list.selectedID == list.projects[0].id)

        list.remove(list.projects[0].id)
        #expect(list.selectedID == list.projects[0].id)
        #expect(list.projects.map(\.name) == ["b", "c"])
    }

    @Test("Tabs are reordered without changing the selection")
    func reordering() {
        var list = DevProjectList()
        for path in ["/tmp/a", "/tmp/b", "/tmp/c"] {
            list.add(URL(fileURLWithPath: path))
        }
        let a = list.projects[0].id
        list.reorder(a, to: 2)
        #expect(list.projects.map(\.name) == ["b", "c", "a"])
        list.reorder(a, to: -1)
        #expect(list.projects.map(\.name) == ["a", "b", "c"])
        list.reorder(a, to: 9)
        #expect(list.projects.map(\.name) == ["b", "c", "a"])
        list.reorder(UUID(), to: 0)
        #expect(list.projects.map(\.name) == ["b", "c", "a"])
        #expect(list.selectedID == list.projects[1].id)
    }

    @Test("A closed project is remembered, reopened as it was, and can be forgotten")
    func history() {
        var list = DevProjectList()
        for path in ["/tmp/a", "/tmp/b"] {
            list.add(URL(fileURLWithPath: path))
        }
        let a = list.projects[0].id
        list.setChatProject("/tmp/claude", app: .claude, for: a)
        list.activeChats = [a.uuidString: "chat"]

        list.remove(a)
        #expect(list.known.map(\.name) == ["b", "a"])

        list.add(URL(fileURLWithPath: "/tmp/a"))
        #expect(list.selectedID == a)
        #expect(list.projects.last?.claudeProject == "/tmp/claude")
        #expect(list.activeChats?[a.uuidString] == "chat")
        #expect(list.closed == nil)

        list.forget(a)
        #expect(list.known.count == 2)
        list.remove(a)
        list.forget(a)
        #expect(list.known.map(\.name) == ["b"])
        #expect(list.activeChats?[a.uuidString] == nil)
    }
}

@Suite("Project files")
struct ProjectFilesTests {
    @Test("Lists folders first, hides VCS metadata and truncates")
    func listing() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["src", ".git"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for file in ["b.txt", ".env", "a.txt", ".DS_Store"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(file))
        }

        let listing = try ProjectFiles.list(root)
        #expect(listing.nodes.map(\.name) == ["src", ".env", "a.txt", "b.txt"])
        #expect(!listing.isTruncated)
        #expect(try ProjectFiles.list(root, limit: 2).isTruncated)
    }

    @Test("Classifies text, binary, oversized and missing files")
    func reading() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = root.appendingPathComponent("a.txt")
        let binary = root.appendingPathComponent("b.bin")
        try Data("xin chào".utf8).write(to: text)
        try Data([1, 0, 2]).write(to: binary)

        #expect(ProjectFiles.read(text) == .text("xin chào"))
        #expect(ProjectFiles.read(binary) == .binary)
        #expect(ProjectFiles.read(text, maxBytes: 2) == .tooLarge(bytes: 9))
        let large = String(repeating: "a", count: ProjectFiles.maxEditableBytes * 3)
        try ProjectFiles.write(large, to: text)
        #expect(ProjectFiles.read(text) == .text(large))
        try ProjectFiles.write(String(repeating: "a", count: ProjectFiles.maxTextBytes + 1), to: text)
        #expect(ProjectFiles.read(text) == .tooLarge(bytes: ProjectFiles.maxTextBytes + 1))
        guard case .unreadable = ProjectFiles.read(root.appendingPathComponent("none")) else {
            Issue.record("A missing file should be unreadable")
            return
        }
    }
}
