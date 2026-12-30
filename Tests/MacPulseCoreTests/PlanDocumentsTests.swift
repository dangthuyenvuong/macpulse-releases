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
        #expect(plan.list().map(\.title) == ["Tính năng"])
        #expect(!manager.fileExists(atPath: plan.folder.path))
        let features = plan.list()[0]
        try plan.create(features)
        try Data("mine".utf8).write(to: features.url)
        try plan.create(features)
        #expect(try String(contentsOf: features.url, encoding: .utf8) == "mine")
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

    @Test func leavesOutTheRetiredDocuments() throws {
        let plan = PlanDocuments(root: try makeRoot())
        try manager.createDirectory(at: plan.folder, withIntermediateDirectories: true)
        for name in ["muc-tieu.md", "lo-trinh.md"] {
            try Data("old".utf8).write(to: plan.folder.appendingPathComponent(name))
        }
        #expect(plan.list().map(\.title) == ["Tính năng"])
        #expect(plan.document(named: "lo-trinh") == nil)
    }

    @Test func listsUnfinishedFeaturesAndAddsOne() throws {
        let plan = PlanDocuments(root: try makeRoot())
        #expect(plan.openFeatures().isEmpty)
        #expect(try plan.addFeature("  Thứ\nnhất ") == "Thứ nhất")
        #expect(try plan.addFeature("Thứ hai") == "Thứ hai")
        #expect(try plan.addFeature("Thứ hai") == "Thứ hai")
        #expect(try plan.addFeature("   ") == nil)
        #expect(plan.openFeatures() == ["Thứ nhất", "Thứ hai"])
        try Data("""
        # Tính năng
        ## Đã có
        - Xong rồi
        ## Đang làm
        - Đang dở
          - chi tiết
        - [x] Đã tick
        - [ ] Chưa tick
        """.utf8).write(to: plan.featuresDocument.url)
        #expect(plan.openFeatures() == ["Đang dở", "Chưa tick"])
        _ = try plan.addFeature("Mới")
        #expect(plan.openFeatures() == ["Đang dở", "Chưa tick", "Mới"])
        #expect(try String(contentsOf: plan.featuresDocument.url, encoding: .utf8).hasSuffix("## Muốn thêm\n\n- Mới\n"))
    }
}

@Suite struct PlanFeaturesTests {
    private func plan(_ text: String) throws -> PlanDocuments {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let plan = PlanDocuments(root: root)
        try FileManager.default.createDirectory(at: plan.folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: plan.featuresDocument.url)
        return plan
    }

    private func content(_ plan: PlanDocuments) throws -> String {
        try String(contentsOf: plan.featuresDocument.url, encoding: .utf8)
    }

    private let text = """
    # Tính năng

    Ghi chú của tôi.

    ## Đã có

    - Cũ

    ## Đang làm

    - [ ] Dở dang
      chi tiết

    ## Muốn thêm

    ```
    - không phải tính năng
    ```

    - Mới
    - Mới

    """

    private func section(_ plan: PlanDocuments, _ kind: PlanFeatureSection.Kind) -> [PlanFeature] {
        plan.featureSections().first { $0.kind == kind }?.features ?? []
    }

    @Test func listsSectionsWithTheirDetails() throws {
        let plan = try plan(text)
        #expect(plan.featureSections().map(\.title) == ["Đang làm", "Muốn thêm", "Đã có"])
        #expect(section(plan, .doing).map(\.details) == [["chi tiết"]])
        #expect(section(plan, .wanted).map(\.text) == ["Mới", "Mới"])
        #expect(Set(section(plan, .wanted).map(\.id)).count == 2)
    }

    @Test func changesOnlyTheLinesOfOneItem() throws {
        let plan = try plan(text)
        try plan.editFeature(section(plan, .doing)[0], to: "Dở  dang lắm")
        #expect(try content(plan) == text.replacingOccurrences(of: "Dở dang", with: "Dở dang lắm"))
        try plan.moveFeature(section(plan, .doing)[0], to: "Đã có")
        #expect(try content(plan).contains("- Cũ\n- Dở dang lắm\n  chi tiết\n\n## Đang làm\n\n## Muốn thêm"))
        try plan.removeFeature(section(plan, .wanted)[1])
        #expect(section(plan, .wanted).map(\.text) == ["Mới"])
        #expect(try content(plan).contains("Ghi chú của tôi."))
        #expect(try content(plan).contains("- không phải tính năng"))
    }

    @Test func refusesAnItemThatIsNoLongerThere() throws {
        let plan = try plan(text)
        let old = section(plan, .done)[0]
        try plan.removeFeature(old)
        #expect(throws: PlanDocuments.FeatureMoved.self) { try plan.removeFeature(old) }
    }
}
