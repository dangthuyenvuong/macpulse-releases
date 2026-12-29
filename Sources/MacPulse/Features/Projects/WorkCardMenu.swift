import AppKit

/// The menu of a task card. It is a native menu placed at the pointer: SwiftUI's
/// `contextMenu` showed up away from the card on the board.
@MainActor
enum WorkCardMenu {
    enum Entry {
        case action(String, () -> Void)
        case submenu(String, [Entry])
        case divider
    }

    static func popUp(_ entries: [Entry]) {
        guard let window = NSApp.keyWindow.flatMap({ $0 is NSPanel ? nil : $0 }) ?? NSApp.mainWindow,
              let view = window.contentView
        else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        // In the content view, the menu takes the window's dark appearance.
        menu(entries).popUp(positioning: nil, at: point, in: view)
    }

    private static func menu(_ entries: [Entry]) -> NSMenu {
        let menu = NSMenu()
        for entry in entries {
            switch entry {
            case .action(let title, let run):
                menu.addItem(Item(title, run))
            case .submenu(let title, let children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = self.menu(children)
                item.isEnabled = !children.isEmpty
                menu.addItem(item)
            case .divider:
                menu.addItem(.separator())
            }
        }
        return menu
    }

    private final class Item: NSMenuItem {
        private let run: () -> Void

        init(_ title: String, _ run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(choose), keyEquivalent: "")
            target = self
        }

        @available(*, unavailable)
        required init(coder: NSCoder) { fatalError("not used") }

        @objc private func choose() { run() }
    }
}
