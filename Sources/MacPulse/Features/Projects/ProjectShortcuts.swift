import AppKit
import SwiftTerm
import SwiftUI

/// Where keys go. It follows AppKit's first responder, so there is only ever one.
enum ProjectFocusRegion {
    case explorer, editor, terminal

    static let editorIdentifier = NSUserInterfaceItemIdentifier("projectEditor")

    @MainActor
    static func of(_ responder: NSResponder?, explorer: NSView?) -> ProjectFocusRegion? {
        var view = responder as? NSView
        while let current = view {
            if current === explorer { return .explorer }
            if current is InputTrackingTerminalView { return .terminal }
            if current.identifier == editorIdentifier { return .editor }
            view = current.superview
        }
        return nil
    }
}

/// An invisible view that holds keyboard focus on behalf of the file tree.
struct ExplorerKeyTarget: NSViewRepresentable {
    let model: ProjectsViewModel

    final class KeyView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        model.explorerView = view
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {}
}

/// Handles the Projects shortcuts while that screen is showing.
struct ProjectShortcutMonitor: NSViewRepresentable {
    let model: ProjectsViewModel

    func makeNSView(context: Context) -> MonitorView { MonitorView(model: model) }
    func updateNSView(_ view: MonitorView, context: Context) {}

    final class MonitorView: NSView {
        private let model: ProjectsViewModel
        private var monitor: Any?
        private var observation: NSKeyValueObservation?

        init(model: ProjectsViewModel) {
            self.model = model
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            observation = nil
            guard let window else { return }

            observation = window.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
                // Later, so views are not updated in the middle of a view update.
                DispatchQueue.main.async { self?.updateFocus() }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // A sheet or alert is its own window and keeps its keys.
                guard let self, event.window === self.window, self.window?.attachedSheet == nil
                else { return event }
                return self.handle(event) ? nil : event
            }
        }

        private func updateFocus() {
            model.focus = ProjectFocusRegion.of(window?.firstResponder, explorer: model.explorerView)
            if let terminal = window?.firstResponder as? InputTrackingTerminalView {
                model.terminalGotFocus(terminal)
            }
        }

        /// Returns true when the key was a shortcut and must go no further.
        private func handle(_ event: NSEvent) -> Bool {
            guard let project = model.selectedProject else { return false }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            let region = ProjectFocusRegion.of(window?.firstResponder, explorer: model.explorerView)

            if let quickOpen = model.quickOpen { return handleQuickOpen(event, quickOpen, flags: flags, key: key) }
            if event.keyCode == 96, flags.isEmpty { // F5, including when SwiftTerm has focus.
                if !event.isARepeat { model.runAndDebug() }
                return true
            }
            if flags == .command, key == "p" {
                model.toggleQuickOpen(in: window)
                return true
            }

            // ⌘1 to ⌘9 pick a project by its place in the tabs.
            if flags == .command, let number = Int(key), (1...9).contains(number) {
                guard model.projects.indices.contains(number - 1) else { return false }
                model.select(model.projects[number - 1].id)
                return true
            }

            // Key code 50 is the backquote key.
            if event.keyCode == 50, flags == .control { return toggleTerminal(region) }
            // No terminal while a table is open.
            if event.keyCode == 50, flags == [.control, .shift], model.scriptTable == nil {
                model.newTerminal(in: project)
                return true
            }

            switch (flags, key) {
            case (.command, "b"):
                model.isSidebarVisible.toggle()
                if !model.isSidebarVisible, region == .explorer { window?.makeFirstResponder(nil) }
                return true
            case (.command, "j"):
                return toggleTerminal(region)
            case ([.command, .shift], "e"):
                model.isSidebarVisible = true
                model.sidebarMode = .explorer
                DispatchQueue.main.async { [model] in model.focusExplorer() }
                return true
            case ([.control, .shift], "g"):
                model.isSidebarVisible = true
                model.sidebarMode = .sourceControl
                return true
            case (.command, "w"):
                if region == .terminal {
                    model.requestCloseActiveTerminal()
                } else if model.sidebarMode == .boards {
                    model.sidebarMode = .explorer
                } else if model.git.selection != nil {
                    model.git.closeDiff()
                } else if let path = model.selectedFile {
                    model.requestCloseTab(path)
                } else {
                    return false
                }
                return true
            default:
                break
            }

            if model.sidebarMode == .boards, region != .terminal { return false }

            // Key codes 33 and 30 are the square brackets.
            if flags == [.command, .shift], event.keyCode == 33 || event.keyCode == 30 {
                let offset = event.keyCode == 33 ? -1 : 1
                if region == .terminal {
                    model.cycleTerminal(by: offset)
                } else {
                    model.cycleTab(by: offset)
                }
                return true
            }

            switch region {
            case .explorer: return handleExplorer(event, flags: flags, key: key)
            case .editor: return handleEditor(flags: flags, key: key)
            case .terminal:
                let terminal = window?.firstResponder as? InputTrackingTerminalView
                return terminal?.willType(event) ?? false
            case nil: return false
            }
        }

        /// While the list is open, other keys are typed into its field.
        private func handleQuickOpen(
            _ event: NSEvent,
            _ quickOpen: QuickOpenModel,
            flags: NSEvent.ModifierFlags,
            key: String
        ) -> Bool {
            if flags == .command, key == "p" || key == "w" {
                // ⌘P again moves down the list, as in VS Code.
                if key == "p" { quickOpen.move(by: 1) } else { model.closeQuickOpen() }
                return true
            }
            // An input method still composing a character keeps these keys.
            if (window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
            switch event.keyCode {
            case 126: quickOpen.move(by: -1)
            case 125: quickOpen.move(by: 1)
            case 53: model.closeQuickOpen()
            case 36, 76:
                if let file = quickOpen.selectedFile { model.openFromQuickOpen(file) }
            default: return false
            }
            return true
        }

        private func toggleTerminal(_ region: ProjectFocusRegion?) -> Bool {
            guard let project = model.selectedProject else { return false }
            // With a table open, the panel there is the script's.
            if model.scriptTable != nil {
                model.isScriptPanelVisible.toggle()
                return true
            }
            model.toggleTerminal(for: project)
            if region == .terminal, !model.terminals(for: project.id).isVisible {
                DispatchQueue.main.async { [model] in model.focusExplorer() }
            }
            return true
        }

        private func handleExplorer(_ event: NSEvent, flags: NSEvent.ModifierFlags, key: String) -> Bool {
            // Arrow and function keys carry extra flags, already filtered out.
            switch (flags, event.keyCode) {
            case ([], 126): model.moveSelection(by: -1)
            case ([], 125): model.moveSelection(by: 1)
            case ([.shift], 126): model.moveSelection(by: -1, extending: true)
            case ([.shift], 125): model.moveSelection(by: 1, extending: true)
            case ([], 123): model.collapseSelection()
            case ([], 124): model.expandSelection()
            // Return, keypad Enter and F2 rename.
            case ([], 36), ([], 76), ([], 120):
                if let node = model.selectedNode { model.beginRename(node) }
            // Delete and forward delete, with or without Command.
            case ([], 51), ([], 117), (.command, 51):
                model.requestTrashSelection()
            case ([], 49):
                if let node = model.selectedNode { model.activate(node) }
            case (.command, 125):
                if let node = model.selectedNode { model.activate(node, pinned: true) }
            default:
                switch (flags, key) {
                case (.command, "c"): model.copySelection(cut: false)
                case (.command, "x"): model.copySelection(cut: true)
                case (.command, "v"): model.paste()
                case (.command, "d"):
                    for node in model.selectedNodes where !model.isRoot(node.path) { model.duplicate(node) }
                case (.command, "n"): model.beginCreate(isFolder: false)
                case ([.command, .shift], "n"): model.beginCreate(isFolder: true)
                default: return false
                }
            }
            return true
        }

        private func handleEditor(flags: NSEvent.ModifierFlags, key: String) -> Bool {
            guard flags == .command, key == "f", let textView = window?.firstResponder as? NSTextView
            else { return false }
            let item = NSMenuItem()
            item.tag = NSTextFinder.Action.showFindInterface.rawValue
            textView.performTextFinderAction(item)
            return true
        }
    }
}

struct ShortcutsSheet: View {
    let onClose: () -> Void

    private static let groups: [(title: String, rows: [(keys: String, action: String)])] = [
        ("Chung", [
            ("⌘1 … ⌘9", "Chuyển sang dự án theo thứ tự tab"),
            ("⌘P", "Mở file nhanh (↑ ↓ chọn, ↩ mở, Esc đóng)"),
            ("⌘B", "Ẩn/hiện cây thư mục"),
            ("F5", "Run and Debug"),
            ("⌘J hoặc ⌃`", "Ẩn/hiện terminal"),
            ("⌃⇧`", "Terminal mới"),
            ("⇧⌘E", "Chuyển focus sang cây thư mục"),
            ("⌃⇧G", "Mở Source Control"),
            ("⌘↩", "Commit (khi đang gõ nội dung commit)"),
            ("⌘S", "Lưu file"),
            ("⌘W", "Đóng tab file, hoặc terminal đang focus"),
            ("⇧⌘[  ⇧⌘]", "Tab trước / sau (file hoặc terminal đang focus)"),
        ]),
        ("Khi focus ở cây thư mục", [
            ("↑ ↓", "Chọn mục trên / dưới (tab xem tạm đổi theo)"),
            ("⇧↑ ⇧↓ hoặc ⇧ bấm", "Chọn nhiều mục liền nhau"),
            ("← →", "Đóng / mở thư mục"),
            ("Space", "Xem file"),
            ("⌘↓", "Mở file và giữ tab"),
            ("↩ hoặc F2", "Đổi tên"),
            ("⌫", "Chuyển vào Thùng rác"),
            ("⌘C  ⌘X  ⌘V", "Sao chép, cắt, dán"),
            ("⌘D", "Nhân bản"),
            ("⌘N  ⇧⌘N", "File mới, thư mục mới"),
            ("Kéo thả", "Di chuyển vào thư mục khác"),
        ]),
        ("Khi focus ở file đang mở", [
            ("⌘F", "Tìm trong file"),
            ("⌘Z  ⇧⌘Z", "Hoàn tác, làm lại"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Phím tắt")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Đóng", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Self.groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.secondaryText)
                            ForEach(group.rows, id: \.keys) { row in
                                HStack {
                                    Text(row.action)
                                    Spacer(minLength: 16)
                                    Text(row.keys)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(Theme.secondaryText)
                                }
                                .font(.system(size: 12.5))
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 440, height: 520)
    }
}
