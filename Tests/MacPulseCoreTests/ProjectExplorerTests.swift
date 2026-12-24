import Foundation
import Testing
@testable import MacPulseCore

@Suite("Project file operations")
struct ProjectFileOperationTests {
    @Test("Create, rename and duplicate never overwrite")
    func operations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try ProjectFileOperations.create(name: "a.txt", in: root, isDirectory: false)
        try Data("kept".utf8).write(to: file)
        #expect(throws: ProjectFileOperationError.alreadyExists("a.txt")) {
            try ProjectFileOperations.create(name: "a.txt", in: root, isDirectory: false)
        }
        #expect(throws: ProjectFileOperationError.invalidName) {
            try ProjectFileOperations.create(name: "../x", in: root, isDirectory: false)
        }

        let copy = try ProjectFileOperations.duplicate(file)
        #expect(copy.lastPathComponent == "a copy.txt")
        #expect(try ProjectFileOperations.duplicate(file).lastPathComponent == "a copy 2.txt")
        #expect(throws: ProjectFileOperationError.alreadyExists("a copy.txt")) {
            try ProjectFileOperations.rename(file, to: "a copy.txt")
        }

        let renamed = try ProjectFileOperations.rename(file, to: "A.txt")
        #expect(try String(contentsOf: renamed, encoding: .utf8) == "kept")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).contains("A.txt"))
    }
}

@Suite("Git status")
struct GitStatusTests {
    @Test("New, ignored and modified entries of a subfolder")
    func parses() {
        let porcelain = "?? app/new.txt\0!! app/dist/\0 M app/src/a.ts\0R  app/b.ts\0app/old.ts\0A  app/lib/added.ts\0 M app/lib/old.ts\0 M other/x\0"
        let status = GitStatus(porcelain: porcelain, prefix: "app/", root: "/p")

        #expect(status.state(of: "/p/new.txt") == .new)
        #expect(status.state(of: "/p/lib/added.ts") == .new)
        #expect(status.state(of: "/p/lib") == .new)
        #expect(status.state(of: "/p/dist/bundle/main.js") == .ignored)
        #expect(status.state(of: "/p/src/a.ts") == .modified)
        #expect(status.state(of: "/p/src") == .modified)
        #expect(status.state(of: "/p/b.ts") == .modified)
        #expect(status.state(of: "/p/old.ts") == nil)
        #expect(status.state(of: "/p/x") == nil)
    }

    @Test("A real repository")
    func loads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["init", "-q", root.path]
        try git.run()
        git.waitUntilExit()
        try Data("skip.log\n".utf8).write(to: root.appendingPathComponent(".gitignore"))
        try Data().write(to: root.appendingPathComponent("skip.log"))

        let status = GitStatus.load(directory: root.path)
        #expect(status.state(of: root.path + "/skip.log") == .ignored)
        #expect(status.state(of: root.path + "/.gitignore") == .new)
    }
}

@Suite("Moving and copying")
struct ProjectFileMoveTests {
    @Test("Moves never overwrite or nest a folder in itself")
    func move() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try ProjectFileOperations.create(name: "dir", in: root, isDirectory: true)
        let inner = try ProjectFileOperations.create(name: "inner", in: folder, isDirectory: true)
        let file = try ProjectFileOperations.create(name: "a.txt", in: root, isDirectory: false)

        #expect(throws: ProjectFileOperationError.intoItself) {
            try ProjectFileOperations.move(folder, into: inner)
        }
        #expect(try ProjectFileOperations.move(file, into: root) == file)
        #expect(try ProjectFileOperations.copy(file, into: folder).lastPathComponent == "a.txt")
        #expect(try ProjectFileOperations.copy(file, into: folder).lastPathComponent == "a copy.txt")
        #expect(throws: ProjectFileOperationError.alreadyExists("a.txt")) {
            try ProjectFileOperations.move(file, into: folder)
        }
        #expect(try ProjectFileOperations.move(file, into: inner).path.hasSuffix("dir/inner/a.txt"))
    }
}
