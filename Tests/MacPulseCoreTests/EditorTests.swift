import Foundation
import Testing
@testable import MacPulseCore

@Suite("Editor tabs")
struct EditorTabsTests {
    @Test("A preview is replaced until it is pinned")
    func preview() {
        var tabs = EditorTabs()
        tabs.open("a")
        tabs.open("b")
        #expect(tabs.paths == ["b"])
        tabs.pin("b")
        tabs.open("c")
        tabs.open("b")
        tabs.open("d")
        #expect(tabs.paths == ["b", "d"])
        #expect(tabs.preview == "d")
        tabs.close("d")
        #expect(tabs.active == "b")
        #expect(tabs.preview == nil)
    }

    @Test("Renames are followed and removed files close")
    func relocate() {
        var tabs = EditorTabs()
        for path in ["a", "b"] {
            tabs.open(path)
            tabs.pin(path)
        }
        tabs.relocate { $0 == "b" ? nil : "z" }
        #expect(tabs.paths == ["z"])
        #expect(tabs.active == "z")
    }
}

@Suite("Saving files")
struct ProjectFileWriteTests {
    @Test("Permissions, byte order mark and symbolic links survive")
    func write() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("run.sh")
        let link = root.appendingPathComponent("link.sh")
        try Data([0xEF, 0xBB, 0xBF, 0x61]).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)

        try ProjectFiles.write("new", to: link)

        #expect(try Data(contentsOf: file) == Data([0xEF, 0xBB, 0xBF] + Array("new".utf8)))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o755)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == file.path)
    }
}
