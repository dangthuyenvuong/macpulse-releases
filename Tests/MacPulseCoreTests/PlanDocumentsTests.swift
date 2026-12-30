import Foundation
import Testing
@testable import MacPulseCore

@Suite struct PlanDocumentsTests {
    private let manager = FileManager.default

    private func makeRoot() throws -> URL {
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func makesAFileOnlyWhenOpenedAndKeepsItsText() throws {
        let plan = PlanDocuments(root: try makeRoot())
        #expect(plan.list().map(\.title) == ["Mục tiêu", "Tính năng", "Lộ trình"])
        #expect(!manager.fileExists(atPath: plan.folder.path))
        let goal = plan.list()[0]
        try plan.create(goal)
        try Data("mine".utf8).write(to: goal.url)
        try plan.create(goal)
        #expect(try String(contentsOf: goal.url, encoding: .utf8) == "mine")
    }

    @Test func listsOtherDocumentsAndRejectsPaths() throws {
        let plan = PlanDocuments(root: try makeRoot())
        try plan.create(try #require(plan.document(named: " Ý tưởng ")))
        #expect(plan.list().last?.title.precomposedStringWithCanonicalMapping == "Ý tưởng")
        #expect(plan.document(named: "../x") == nil)
        #expect(plan.document(named: "a/b") == nil)
    }

    @Test func refusesALinkedFolder() throws {
        let root = try makeRoot()
        let elsewhere = try makeRoot()
        try manager.createDirectory(at: root.appendingPathComponent(".macpulse"), withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: root.appendingPathComponent(".macpulse/plan"), withDestinationURL: elsewhere)
        let plan = PlanDocuments(root: root)
        #expect(throws: (any Error).self) { try plan.create(plan.list()[0]) }
        #expect(try manager.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }
}
