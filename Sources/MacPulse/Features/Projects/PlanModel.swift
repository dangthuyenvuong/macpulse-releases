import AppKit
import MacPulseCore

/// A chat of Claude Code to show in the popup.
struct ChatBubbleRequest: Equatable {
    let project: UUID
    let folder: String
    let session: String
}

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

    /// Has Claude check every feature's status in a background chat, shown in the
    /// popup. Only ever on a click: it sends the prompt and spends tokens.
    func reviewFeatures() {
        guard let project = selectedProject, let store = planStore(project),
              !startingReviews.contains(project.id) else { return }
        let id = project.id
        let file = store.featuresDocument.url
        guard !isDirty(file.path) else {
            errorMessage = UnsavedFeatures().localizedDescription
            return
        }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: ChatApp.claude.bundleID) != nil else {
            errorMessage = "Chưa cài app Claude."
            return
        }
        guard let folder = taskChatFolder(.claude, of: project) else { return }
        startingReviews.insert(id)
        Task {
            defer { startingReviews.remove(id) }
            // One still at work is shown again rather than paid for twice.
            if let session = featureReviews[id], let job = await claude.backgroundJob(of: session),
               job.isBusy || job.isWaiting {
                chatBubbleRequest = ChatBubbleRequest(project: id, folder: folder, session: session)
                return
            }
            let arguments = BackgroundOptions().arguments(
                name: "Duyệt tính năng", prompt: FeatureReviewPrompt.text(file: file.path)
            )
            let started = await Task.detached { () -> (session: String?, problem: String?) in
                guard let cli = ClaudeCLI.find() else {
                    return (nil, "Không tìm thấy lệnh claude có chạy nền. Cập nhật Claude Code.")
                }
                let status = try? cli.run(["auth", "status"], directory: folder)
                guard ClaudeCLI.isLoggedIn(status?.text ?? "") != false else {
                    return (nil, "Claude Code chưa đăng nhập. Chạy “claude auth login” trong terminal.")
                }
                do {
                    let output = try cli.run(arguments, directory: folder, timeout: 90)
                    guard output.status == 0, let job = ClaudeCLI.backgroundID(output.text) else {
                        return (nil, output.text.contains("Workspace not trusted")
                            ? "Claude Code chưa tin cậy thư mục này. Chạy “claude” trong terminal của dự án một lần."
                            : String(output.text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(600)))
                    }
                    for _ in 0..<10 {
                        let list = try? cli.run(["agents", "--json", "--all"], directory: folder)
                        if let session = ClaudeCLI.sessionID(ofJob: job, in: list?.text ?? ""),
                           UUID(uuidString: session) != nil {
                            return (session, nil)
                        }
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    return (nil, "Đã chạy duyệt nhưng chưa đọc được chat. Mở nó trong app Claude.")
                } catch {
                    return (nil, error.localizedDescription)
                }
            }.value
            guard let session = started.session else {
                errorMessage = "Không duyệt được tính năng: \(started.problem ?? "")"
                return
            }
            featureReviews[id] = session
            if project.chatProject(for: .claude) == nil { setChatProject(folder, app: .claude, for: id) }
            chatBubbleRequest = ChatBubbleRequest(project: id, folder: folder, session: session)
        }
    }

    /// Opens a chat just started in the background, live while it is at work.
    func showBackgroundChat(_ session: String) async {
        // Its records and Remote Control address appear a moment after it starts.
        for _ in 0..<40 {
            if let url = await claude.backgroundJob(of: session)?.liveURL, NSWorkspace.shared.open(url) {
                return ClaudeDock.shared.placeWhenReady()
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard await releaseBackgroundChat(session), let url = ChatApp.claude.chatURL(id: session),
              NSWorkspace.shared.open(url) else { return }
        ClaudeDock.shared.placeWhenReady()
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
