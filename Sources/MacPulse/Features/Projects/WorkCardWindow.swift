import AppKit
import MacPulseCore
import SwiftUI

extension Notification.Name {
    /// Posted before the task window goes, while its editor can still save.
    static let workCardWillClose = Notification.Name("MacPulse.workCardWillClose")
}

/// The window of one task. It is not modal: it can be moved aside and resized
/// while the board and the rest of the app stay usable.
final class WorkCardPanel: NSPanel {
    override func close() {
        NotificationCenter.default.post(name: .workCardWillClose, object: self)
        super.close()
        // Later: the close may come from a button inside the content.
        DispatchQueue.main.async { [self] in contentViewController = nil }
    }

    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
enum WorkCardWindow {
    private(set) static var current: WorkCardPanel?
    private static var projectID: UUID?

    static func show(
        _ card: WorkCard, board: UUID, project: UUID, boards: WorkBoards,
        store: WorkBoardStore?, model: ProjectsViewModel
    ) {
        let frame = current?.frame
        current?.close()

        let blocks = store.map { store in
            MarkdownBlockSupport(
                imageURL: { store.imageURL($0, board: board) },
                addImage: { try store.addImage($0, board: board) }
            )
        }
        let content = WorkCardContent(
            model: model, projectID: project, boardID: board, card: card, blocks: blocks, boards: boards
        )
        let controller = NSHostingController(rootView: content)
        // The user sizes the window, not the content.
        controller.sizingOptions = []
        let panel = WorkCardPanel(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 720),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        panel.title = "Công việc"
        panel.contentViewController = controller
        panel.contentMinSize = NSSize(width: 560, height: 420)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        if let frame {
            panel.setFrame(frame, display: false)
        } else if !panel.setFrameUsingName("workCard") {
            panel.setContentSize(NSSize(width: 820, height: 720))
            panel.center()
        }
        panel.setFrameAutosaveName("workCard")
        current = panel
        projectID = project
        panel.makeKeyAndOrderFront(nil)
    }

    static func close(ifFor project: UUID) {
        guard project == projectID else { return }
        current?.close()
        current = nil
    }
}

private struct WorkCardContent: View {
    let model: ProjectsViewModel
    let projectID: UUID
    let boardID: UUID
    let card: WorkCard
    let blocks: MarkdownBlockSupport?
    /// What was last seen, for when another project's boards are loaded.
    @State var boards: WorkBoards

    private var live: WorkBoards { model.loadedBoards(of: projectID) ?? boards }

    var body: some View {
        Group {
            if let board = live.boards.first(where: { $0.id == boardID }) {
                WorkCardEditor(card: card, board: board, blocks: blocks, change: change) {
                    WorkCardWindow.current?.close()
                }
                .id(card.id)
            } else {
                Color.clear.onAppear { WorkCardWindow.current?.close() }
            }
        }
        .onChange(of: model.loadedBoards(of: projectID)) { _, new in
            if let new { boards = new }
        }
    }

    private func change(_ edit: (inout WorkBoard) -> Void) -> Bool {
        let next = model.updateBoards(of: projectID, fallback: live) { data in
            if let i = data.boards.firstIndex(where: { $0.id == boardID }) { edit(&data.boards[i]) }
        }
        if let next { boards = next }
        return next != nil
    }
}
