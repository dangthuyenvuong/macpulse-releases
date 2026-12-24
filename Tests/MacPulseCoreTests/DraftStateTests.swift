import Foundation
import MacPulseCore
import Testing

struct DraftStateTests {
    private func temporaryStore() -> AppStateStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        return AppStateStore(fileURL: directory.appendingPathComponent("state.json"))
    }

    @Test func draftsSurviveASaveAndLoad() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        var project = AppState.Project()
        project.drafts = ["/p/a.txt": AppState.Draft(text: "mới\n", base: "cũ\n")]
        var state = AppState()
        state.projects["id"] = project

        try store.save(state)

        #expect(store.load() == state)
    }

    @Test func stateWithoutDraftsStillLoads() throws {
        let json = #"{"projects":{"id":{"expanded":[]}}}"#
        let state = try JSONDecoder().decode(AppState.self, from: Data(json.utf8))
        #expect(state.projects["id"] != nil)
        #expect(state.projects["id"]?.drafts == nil)
    }

    @Test func unreadableStateIsSetAside() throws {
        let store = temporaryStore()
        let directory = store.fileURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: store.fileURL)

        #expect(store.load() == AppState())

        let backup = store.fileURL.appendingPathExtension("bak")
        #expect(try String(contentsOf: backup, encoding: .utf8) == "broken")
    }
}
