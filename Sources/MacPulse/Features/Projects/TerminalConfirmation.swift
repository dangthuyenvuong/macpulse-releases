import AppKit
import MacPulseCore
import SwiftUI

/// Asks before anything that would lose work: closing a terminal with a command
/// running, or dropping unsaved text. Quitting stops no command and keeps unsaved
/// text as drafts, so it only asks if the drafts cannot be written.
@MainActor
enum TerminalConfirmation {
    /// Set once the window close was confirmed, so quitting does not ask again.
    private static var quitConfirmed = false

    static func closeTerminal(_ session: TerminalSession) -> Bool {
        !session.hasRunningCommand || ask(
            title: "Đóng terminal “\(session.title)”?",
            message: "Lệnh đang chạy trong terminal này sẽ bị dừng.",
            action: "Đóng terminal"
        )
    }

    static func closeTerminals(_ sessions: [TerminalSession]) -> Bool {
        let running = sessions.filter(\.hasRunningCommand).count
        return running == 0 || ask(
            title: "Đóng \(sessions.count) terminal?",
            message: "\(running) terminal đang chạy lệnh. Các lệnh này sẽ bị dừng.",
            action: "Đóng terminal"
        )
    }

    static func quit() -> Bool {
        let model = ProjectsViewModel.shared
        var unsaved = model.unsavedPaths().filter { TableRef(path: $0) == nil }
        // Edits to database rows are not kept across launches.
        let tables = model.unsavedPaths().count - unsaved.count
        if !quitConfirmed, tables > 0, !ask(
            title: "Thoát MacPulse?",
            message: "\(tables) bảng có thay đổi chưa lưu vào database. Các thay đổi này sẽ mất.",
            action: "Thoát không lưu"
        ) { return false }
        if !unsaved.isEmpty, AppStateController.shared.save() { unsaved = [] }
        guard !quitConfirmed, !unsaved.isEmpty else { return true }

        switch askToSave(title: "Thoát MacPulse?",
                         message: "Không giữ tạm được \(unsaved.count) file chưa lưu.",
                         save: "Lưu tất cả và thoát", discard: "Thoát không lưu") {
        case .save: quitConfirmed = unsaved.allSatisfy { model.save($0) }
        case .discard: quitConfirmed = true
        case .cancel: quitConfirmed = false
        }
        return quitConfirmed
    }

    enum SaveChoice { case save, discard, cancel }

    static func closeFile(_ name: String) -> SaveChoice {
        askToSave(title: "Lưu thay đổi của “\(name)”?",
                  message: "Nếu không lưu, thay đổi sẽ mất.", save: "Lưu", discard: "Không lưu")
    }

    static func runLine(_ line: String) -> Bool {
        ask(title: "Chỉ chạy dòng này?",
            message: "Câu lệnh có vẻ còn tiếp ở dòng khác, chạy riêng dòng này có thể sửa hoặc xóa nhiều hơn ý bạn. "
                + "Muốn chạy cả câu, hãy bôi đen nó.\n\n\(line.prefix(300))",
            action: "Chạy dòng này")
    }

    static func overwrite(_ name: String) -> Bool {
        ask(title: "Ghi đè “\(name)”?",
            message: "File đã bị thay đổi bên ngoài từ lúc bạn mở. Lưu sẽ ghi đè các thay đổi đó.",
            action: "Ghi đè")
    }

    private static func askToSave(title: String, message: String, save: String, discard: String) -> SaveChoice {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: save)
        alert.addButton(withTitle: discard).hasDestructiveAction = true
        alert.addButton(withTitle: "Hủy").keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    private static func ask(title: String, message: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message

        // Return must not trigger the destructive choice; Escape cancels.
        let confirm = alert.addButton(withTitle: action)
        confirm.hasDestructiveAction = true
        confirm.keyEquivalent = ""
        alert.addButton(withTitle: "Hủy").keyEquivalent = "\u{1b}"

        return alert.runModal() == .alertFirstButtonReturn
    }

    static func resumeActiveChat(_ title: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Chat này vừa hoạt động"
        alert.informativeText = "“\(title)” có thể đang mở ở nơi khác. Mở cùng lúc hai nơi dễ làm lẫn nội dung chat."
        alert.addButton(withTitle: "Hủy")
        alert.addButton(withTitle: "Vẫn mở")
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func cannotRun(_ name: String, reason: String) {
        let alert = NSAlert()
        alert.messageText = "Không chạy được “\(name)”"
        alert.informativeText = reason
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// Closing the last window quits the app, so the question has to come before
/// the window is gone.
struct WindowCloseGuard: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { GuardView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class GuardView: NSView {
        private var proxy: WindowDelegateProxy?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Wait until SwiftUI has set its own delegate.
            DispatchQueue.main.async { [weak self] in
                guard let self, proxy == nil, let window else { return }
                let proxy = WindowDelegateProxy(original: window.delegate)
                self.proxy = proxy
                window.delegate = proxy
            }
        }
    }
}

/// Adds `windowShouldClose` and passes everything else to SwiftUI's delegate.
private final class WindowDelegateProxy: NSObject, NSWindowDelegate {
    nonisolated(unsafe) private weak var original: (any NSWindowDelegate)?

    init(original: (any NSWindowDelegate)?) {
        self.original = original
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard original?.windowShouldClose?(sender) ?? true else { return false }
        return TerminalConfirmation.quit()
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        original
    }
}
