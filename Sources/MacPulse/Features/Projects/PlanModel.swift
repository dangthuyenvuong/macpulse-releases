import AppKit
import MacPulseCore

/// The plan documents of the project whose boards are shown.
extension ProjectsViewModel {
    /// The one shown in place of the board.
    var planDocumentPath: String? {
        selectedProject.flatMap { openPlanDocuments[$0.id] }
    }

    func reloadPlan(_ project: DevProject) {
        let next = planStore(project)?.list() ?? []
        if planDocuments != next { planDocuments = next }
        let sections = planStore(project)?.featureSections() ?? []
        if planSections != sections { planSections = sections }
        // Deleted or renamed outside: back to the board, unless there is unsaved text.
        if let path = openPlanDocuments[project.id], !isDirty(path),
           !FileManager.default.fileExists(atPath: path) {
            openPlanDocuments[project.id] = nil
        }
    }

    func openPlan(_ document: PlanDocuments.Document) {
        guard let project = selectedProject, let store = planStore(project) else { return }
        do {
            try store.create(document)
        } catch {
            errorMessage = "Không tạo được “\(document.title)”: \(error.localizedDescription)"
            return
        }
        openPlanDocuments[project.id] = document.url.path
        openFile(document.url.path)
        reloadPlan(project)
    }

    func closePlan() {
        guard let id = selectedProject?.id else { return }
        openPlanDocuments[id] = nil
    }

    func addPlan(named name: String) {
        guard let project = selectedProject, let document = planStore(project)?.document(named: name) else {
            NSSound.beep()
            return
        }
        openPlan(document)
    }

    func trashPlan(_ document: PlanDocuments.Document) {
        guard let project = selectedProject else { return }
        do {
            try FileManager.default.trashItem(at: document.url, resultingItemURL: nil)
        } catch {
            errorMessage = "Không xóa được “\(document.title)”: \(error.localizedDescription)"
            return
        }
        if openPlanDocuments[project.id] == document.url.path { openPlanDocuments[project.id] = nil }
        closeTab(document.url.path)
        reloadPlan(project)
    }

    /// The unfinished features a task can be given; nil when the project has no plan.
    func openFeatures(of projectID: UUID) -> [String]? {
        list.known.first { $0.id == projectID }.flatMap(planStore)?.openFeatures()
    }

    /// Writes a new feature in the plan. Throws rather than writing under text
    /// that is still unsaved.
    func addFeature(_ name: String, to projectID: UUID) throws -> String? {
        guard let project = list.known.first(where: { $0.id == projectID }),
              let store = planStore(project) else { return nil }
        guard !isDirty(store.featuresDocument.url.path) else { throw UnsavedFeatures() }
        let added = try store.addFeature(name)
        if selectedProject?.id == project.id { reloadPlan(project) }
        return added
    }

    /// A change to the features from their list; false when it was not made.
    @discardableResult
    func changeFeatures(_ change: (PlanDocuments) throws -> Void) -> Bool {
        guard let project = selectedProject, let store = planStore(project) else { return false }
        defer { reloadPlan(project) }
        do {
            guard !isDirty(store.featuresDocument.url.path) else { throw UnsavedFeatures() }
            try change(store)
            return true
        } catch {
            errorMessage = "Không lưu được tính năng: \(error.localizedDescription)"
            return false
        }
    }

    /// The tasks of a reworded feature follow it.
    func renameFeature(_ feature: PlanFeature, to name: String) {
        let words = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty, words != feature.text,
              changeFeatures({ try $0.editFeature(feature, to: words) }) else { return }
        let old = String(feature.text.prefix(300)), new = String(words.prefix(300))
        guard workBoards?.boards.contains(where: { $0.cards.contains { $0.features?.contains(old) == true } }) == true
        else { return }
        updateBoards { boards in
            for board in boards.boards.indices {
                for card in boards.boards[board].cards.indices {
                    boards.boards[board].cards[card].features = boards.boards[board].cards[card].features?
                        .map { $0 == old ? new : $0 }
                }
            }
        }
    }

    private func planStore(_ project: DevProject) -> PlanDocuments? {
        guard let folder = try? project.loadFolders().first,
              !TaskWorktree.isTaskWorktree(folder.path) else { return nil }
        return PlanDocuments(root: URL(fileURLWithPath: folder.path, isDirectory: true))
    }
}

private struct UnsavedFeatures: LocalizedError {
    var errorDescription: String? { "Tài liệu Tính năng còn chữ chưa lưu. Lưu nó (⌘S) rồi thêm." }
}
