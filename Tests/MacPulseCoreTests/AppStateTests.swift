import Foundation
import Testing
@testable import MacPulseCore

struct AppStateTests {
    private func temporaryStore() -> AppStateStore {
        AppStateStore(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-state-\(UUID().uuidString)/state.json"))
    }

    @Test func savesAndLoadsStateReadableOnlyByTheUser() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        #expect(store.load() == AppState())

        var state = AppState()
        state.section = "projects"
        var project = AppState.Project()
        project.sidebarMode = "claude"
        project.openFile = "/tmp/a.swift"
        project.terminals = AppState.Terminals(
            sessions: [.init(number: 2, directory: "/tmp", output: "xin chào")],
            activeIndex: 0, isVisible: true, nextNumber: 3
        )
        state.projects["id"] = project

        try store.save(state)
        try store.save(state)
        #expect(store.load() == state)
        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
    }

    @Test func corruptStateStartsFresh() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        try store.save(AppState())
        try Data("{".utf8).write(to: store.fileURL)
        #expect(store.load() == AppState())
    }

    @Test func transcriptKeepsTheTailWithoutBlankRows() {
        #expect(TerminalTranscript.trimmed("a\nb\nc\n   \n\n", maxLines: 2) == "b\nc")
        #expect(TerminalTranscript.trimmed("abcdef", maxCharacters: 3) == "def")
        #expect(TerminalTranscript.trimmed("\n\n") == "")
    }

    @Test func readsAProcessWorkingDirectory() {
        let expected = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .resolvingSymlinksInPath().path
        #expect(ProcessWorkingDirectory.of(getpid()) == expected)
    }
}
