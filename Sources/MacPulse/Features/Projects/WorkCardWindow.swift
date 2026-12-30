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
    /// Called once, when the window that was open goes.
    var onClose: (() -> Void)?

    override func close() {
        // A word still being composed by an input method is not saved otherwise.
        (firstResponder as? NSTextView)?.unmarkText()
        NotificationCenter.default.post(name: .workCardWillClose, object: self)
        parent?.removeChildWindow(self)
        super.close()
        onClose?()
        onClose = nil
        // Later: the close may come from a button inside the content.
        DispatchQueue.main.async { [self] in contentViewController = nil }
    }

    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
enum WorkCardWindow {
    private(set) static var current: WorkCardPanel?
    private static var projectID: UUID?
    private static var boardID: UUID?
    private static var cardID: UUID?

    struct Opened {
        let project: UUID
        let board: UUID
        let card: UUID
    }

    /// What the window shows, or showed last.
    static var opened: Opened? {
        guard let projectID, let boardID, let cardID else { return nil }
        return Opened(project: projectID, board: boardID, card: cardID)
    }
    private static weak var model: ProjectsViewModel?

    static func show(
        _ card: WorkCard, board: UUID, project: UUID, boards: WorkBoards,
        store: WorkBoardStore?, model: ProjectsViewModel, takesKeyboard: Bool = true
    ) {
        let frame = current?.frame
        current?.close()

        let blocks = store.map { store in
            MarkdownBlockSupport(
                imageURL: { store.imageURL($0, board: board) },
                addImage: { try store.addImage($0, board: board) },
                // A picture left behind is harmless, so a failure says nothing.
                discardUnused: { try? store.trashUnusedImages(board: board, keeping: $0) }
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
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        if let frame {
            panel.setFrame(frame, display: false)
        } else if !panel.setFrameUsingName("workCard") {
            panel.setContentSize(NSSize(width: 820, height: 720))
            panel.center()
        }
        panel.setFrameAutosaveName("workCard")
        panel.onClose = { [weak model] in
            model?.openedCard = nil
            model?.flashCard(card.id)
        }
        model.openedCard = card.id
        current = panel
        projectID = project
        boardID = board
        cardID = card.id
        self.model = model
        if takesKeyboard { panel.makeKeyAndOrderFront(nil) } else { panel.orderFront(nil) }
        watchWindows()
        place()
    }

    private static let tabBarHeight: CGFloat = 32
    private static var isWatching = false

    private static var mainWindow: NSWindow? {
        NSApp.windows.first { !($0 is NSPanel) && $0.isVisible && $0.canBecomeMain }
    }

    /// A child of the main window stays above the board without floating over
    /// other apps. macOS hides a child on any other display than its parent's,
    /// so the task window is one only while it is wholly on that display.
    private static func place() {
        guard let panel = current, panel.isVisible, let main = mainWindow, let home = main.screen else { return }
        let shares = !NSScreen.screens.contains { $0 != home && $0.frame.intersects(panel.frame) }
        if shares, panel.parent == nil {
            main.addChildWindow(panel, ordered: .above)
        } else if !shares, let parent = panel.parent {
            parent.removeChildWindow(panel)
            panel.orderFront(nil)
        }
    }

    /// Places the window once a drag is over.
    private static func settle() {
        guard NSEvent.pressedMouseButtons == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { settle() }
            return
        }
        place()
    }

    private static func watchWindows() {
        guard !isWatching else { return }
        isWatching = true
        // A click on the main window puts the task away, and still does what it
        // was for. Popovers, sheets and other apps are not "outside".
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            let window = event.window
            MainActor.assumeIsolated {
                guard let panel = current, panel.isVisible, panel.attachedSheet == nil,
                      let window, window === mainWindow else { return }
                // A project tab: the switch puts the task away and brings it back.
                if model?.isOnScreen == true,
                   event.locationInWindow.y >= window.frame.height - tabBarHeight { return }
                panel.close()
            }
            return event
        }
        let center = NotificationCenter.default
        // Let go before a drag begins, so the window shows all the way across.
        center.addObserver(forName: NSWindow.willMoveNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let panel = current, window === panel || window === mainWindow else { return }
                panel.parent?.removeChildWindow(panel)
                // A click on the title bar alone moves nothing and tells no one.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { settle() }
            }
        }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    guard current != nil, window === current || window === mainWindow else { return }
                    // Later: attaching moves the window, which posts again.
                    DispatchQueue.main.async { settle() }
                }
            }
        }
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
                WorkCardEditor(
                    card: card, board: board, model: model, projectID: projectID, blocks: blocks, change: change
                ) {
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
