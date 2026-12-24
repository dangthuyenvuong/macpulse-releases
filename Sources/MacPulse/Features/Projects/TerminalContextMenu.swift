import AppKit

/// What the terminal's right click menu needs from outside the view.
struct TerminalMenuActions {
    var rename: () -> Void
    var newTerminal: () -> Void
    var clear: () -> Void
    var close: () -> Void
}

extension InputTrackingTerminalView {
    /// Right clicks reach this unless the running program uses the mouse itself;
    /// Shift and right click always does.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let actions = menuActions else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(ClosureMenuItem("Sao chép", key: "c", isEnabled: selectionActive) { [weak self] in
            self?.copy(menu)
        })
        let canPaste = NSPasteboard.general.string(forType: .string) != nil
        menu.addItem(ClosureMenuItem("Dán", key: "v", isEnabled: canPaste) { [weak self] in
            self?.markUsed()
            self?.paste(menu)
        })
        menu.addItem(ClosureMenuItem("Chọn tất cả", key: "a") { [weak self] in self?.selectAll(nil) })
        menu.addItem(ClosureMenuItem("Xoá màn hình", action: actions.clear))
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Đổi tên…", action: actions.rename))
        menu.addItem(ClosureMenuItem("Terminal mới", action: actions.newTerminal))
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Đóng terminal", action: actions.close))
        return menu
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let onChoose: () -> Void

    init(_ title: String, key: String = "", isEnabled: Bool = true, action onChoose: @escaping () -> Void) {
        self.onChoose = onChoose
        super.init(title: title, action: #selector(choose), keyEquivalent: key)
        target = self
        self.isEnabled = isEnabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func choose() { onChoose() }
}
