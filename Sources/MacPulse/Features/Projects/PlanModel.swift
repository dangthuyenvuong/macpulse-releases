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

    private func planStore(_ project: DevProject) -> PlanDocuments? {
        guard let folder = try? project.loadFolders().first,
              !TaskWorktree.isTaskWorktree(folder.path) else { return nil }
        return PlanDocuments(root: URL(fileURLWithPath: folder.path, isDirectory: true))
    }
}
