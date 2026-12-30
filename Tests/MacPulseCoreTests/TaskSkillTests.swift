import Foundation
import Testing
@testable import MacPulseCore

@Suite struct TaskSkillTests {
    private let manager = FileManager.default

    private func makeHome(_ apps: [String]) throws -> URL {
        let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for app in apps {
            try manager.createDirectory(at: home.appendingPathComponent(app), withIntermediateDirectories: true)
        }
        return home
    }

    private func file(_ home: URL, _ app: String) -> URL {
        home.appendingPathComponent("\(app)/skills/macpulse-tasks/SKILL.md")
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @Test func installsOnlyForInstalledApps() throws {
        let home = try makeHome([".claude"])
        try TaskSkill(home: home).sync()
        #expect(read(file(home, ".claude")) == TaskSkill.text)
        #expect(!manager.fileExists(atPath: home.appendingPathComponent(".codex").path))
    }

    @Test func keepsWhatTheUserEditedOrDeleted() throws {
        let home = try makeHome([".claude", ".codex"])
        let skill = TaskSkill(home: home)
        try skill.sync()
        try Data("mine".utf8).write(to: file(home, ".claude"))
        try manager.removeItem(at: file(home, ".codex"))
        try skill.sync()
        #expect(read(file(home, ".claude")) == "mine")
        #expect(!manager.fileExists(atPath: file(home, ".codex").path))
    }

    @Test func turningOffRemovesUneditedCopiesAndOnBringsThemBack() throws {
        let home = try makeHome([".claude", ".codex"])
        let skill = TaskSkill(home: home)
        try skill.sync()
        try Data("mine".utf8).write(to: file(home, ".codex"))
        try skill.setEnabled(false)
        #expect(!manager.fileExists(atPath: file(home, ".claude").path))
        try skill.sync()
        #expect(!manager.fileExists(atPath: file(home, ".claude").path))
        try skill.setEnabled(true)
        #expect(read(file(home, ".claude")) == TaskSkill.text)
        #expect(read(file(home, ".codex")) == "mine")
    }

    /// The samples an AI copies must be files the app can load.
    @Test func samplesLoadAsABoard() throws {
        let samples = TaskSkill.text.components(separatedBy: "```json\n").dropFirst()
            .map { $0.components(separatedBy: "```")[0] }
        #expect(samples.count == 2)
        let root = try makeHome([])
        let boards = root.appendingPathComponent(".macpulse/boards")
        let board = boards.appendingPathComponent("5C3E747C-59BC-4024-9FB4-AE791E24FF57")
        try manager.createDirectory(at: board.appendingPathComponent("tasks"), withIntermediateDirectories: true)
        try Data(samples[0].utf8).write(to: board.appendingPathComponent("board.json"))
        try Data(samples[1].utf8).write(
            to: board.appendingPathComponent("tasks/551901DF-C708-440C-B316-E833C449C8C9.json")
        )
        let store = WorkBoardStore(
            projectsFile: root.appendingPathComponent("projects.json"), project: UUID(), root: root
        )
        let loaded = try #require(try store.load()?.boards.first)
        #expect(loaded.cards.map(\.columnID) == [loaded.columns[0].id])
        #expect(loaded.cards.first?.todos.total == 1)
    }
}
