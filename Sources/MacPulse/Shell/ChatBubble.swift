import AppKit
import MacPulseCore
import SwiftUI

/// The floating buttons, one for each app, that bring Claude or ChatGPT up over whatever screen is
/// open. The app's window is laid in a popup by `ClaudeDock` and put on the last
/// chat of the open project.
struct ChatBubble: View {
    /// Where the chat app is already part of the screen.
    let isHidden: Bool

    /// The app the popup is for; nil while it is closed.
    @State private var openApp: ChatApp?
    /// Set once the popup has stopped growing, so the window is laid on its final frame.
    @State private var isSettled = false
    /// Whether an app was docked before the popup, which then keeps it.
    @State private var wasDocked = false
    /// Kept while the popup is closed, so a new chat still reads as one.
    @State private var picks: [ChatApp: ChatPick] = [:]
    @State private var folders: [ChatApp: String] = [:]
    /// The project each app was last brought up for.
    @State private var followed: [ChatApp: UUID] = [:]

    private var model: ProjectsViewModel { .shared }

    private static let size: CGFloat = 40
    private static let inset: CGFloat = 16
    private static let spring = Animation.spring(response: 0.32, dampingFraction: 0.74)
    /// Grows out of the buttons and shrinks back into them.
    private static let bubbling = AnyTransition.scale(scale: 0.05, anchor: .bottomTrailing).combined(with: .opacity)

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                Color.clear.allowsHitTesting(false)

                if !isHidden {
                    if let app = openApp {
                        popup(app)
                            .background(ChatArea { dismiss() })
                            .frame(
                                width: min(820, proxy.size.width - 88),
                                height: min(780, proxy.size.height - 112)
                            )
                            .padding(.trailing, Self.inset)
                            // Above the buttons: the window shows through the
                            // popup, and would cut anything drawn over it.
                            .padding(.bottom, Self.size + Self.inset + 10)
                            .transition(Self.bubbling)
                    }
                    bubbles
                        // A click here is for one of the buttons.
                        .background(ChatArea())
                        .padding(Self.inset)
                }
            }
        }
        .onChange(of: isHidden) { _, hidden in
            // The screen's own dock takes over, so nothing is given back.
            if hidden { dismiss(restoring: false) }
        }
        .onChange(of: model.selectedProject?.id) { _, _ in
            // A closed popup catches up when it is opened.
            guard let app = openApp, isSettled else { return }
            Task { await follow(app) }
        }
        .onChange(of: model.chatBubbleRequest) { _, request in
            guard let request else { return }
            model.chatBubbleRequest = nil
            guard !isHidden, model.selectedProject?.id == request.project else { return }
            open(.claude, showing: request)
        }
        .task { applyDebugHook() }
    }

    /// One button for each app. A click on the open one closes the popup.
    private var bubbles: some View {
        HStack(spacing: 8) {
            ForEach(ChatApp.allCases, id: \.self) { app in
                ChatBubbleButton(app: app, size: Self.size, isOpen: openApp == app, hasTooltip: openApp == nil) {
                    if openApp == app { dismiss() } else { open(app) }
                }
            }
        }
    }

    private func popup(_ app: ChatApp) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ChatAppIcon(app: app)
                Text(app.title)
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
                ChatThreadBar(
                    app: app,
                    pick: Binding(get: { picks[app] }, set: { picks[app] = $0 }),
                    folder: Binding(get: { folders[app] }, set: { folders[app] = $0 })
                )
                // Each app and project has its own lists.
                .id("\(app.rawValue) \(followed[app]?.uuidString ?? "")")
                Spacer(minLength: 0)
                IconButton(title: "Đóng", icon: "xmark") { dismiss() }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)

            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)

            Group {
                if isSettled {
                    ClaudeDockPanel(app: app, undockTitle: "Đóng") { dismiss() }
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.sidebarBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
    }

    private func open(_ app: ChatApp, showing request: ChatBubbleRequest? = nil) {
        let dock = ClaudeDock.shared
        if openApp == nil {
            wasDocked = dock.hasDocked
            isSettled = false
        }
        dock.use(app)
        // Before the header appears, so it never lists the project before.
        if model.selectedProject?.id != followed[app] { forget(app) }
        if let request {
            followed[app] = request.project
            folders[app] = request.folder
            picks[app] = ChatPick(id: request.session, date: Date())
        }
        withAnimation(Self.spring) { openApp = app }
        Task {
            if !isSettled {
                try? await Task.sleep(for: .milliseconds(400))
                guard openApp != nil else { return }
                isSettled = true
                // Once the area has said where it is.
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard openApp == app else { return }
            dock.show()
            if let request {
                await model.showBackgroundChat(request.session)
                // Its records are written while it starts.
                picks[app] = ChatPick(id: request.session, date: Date())
            } else {
                await follow(app)
            }
        }
    }

    /// Drops what was picked for another project.
    private func forget(_ app: ChatApp) {
        folders[app] = nil
        picks[app] = nil
        followed[app] = model.selectedProject?.id
    }

    /// Brings the app to the open project's last chat, the one written in most
    /// recently, or a new one where there is none. A chat picked in the popup
    /// since then stays.
    private func follow(_ app: ChatApp) async {
        if model.selectedProject?.id != followed[app] { forget(app) }
        guard let project = model.selectedProject,
              let folder = await model.chatFolder(app, of: project) else { return }
        let chats = await model.loadChats(app, of: folder)
        let focused = await model.catalog(app).focusedSession()
        // Another project or app may have been picked in the meantime.
        guard openApp == app, model.selectedProject?.id == project.id else { return }

        let last = chats
            .filter { !$0.isArchived && !model.isChatDone($0) && FileManager.default.fileExists(atPath: $0.directory) }
            .max { $0.lastActivity < $1.lastActivity }
        // Unless another was picked in the app itself after that.
        if let pick = picks[app], pick.date > last?.lastActivity ?? .distantPast,
           focused.map({ $0.date <= pick.date }) ?? true { return }
        folders[app] = folder
        picks[app] = nil
        // Already there: a link would only reload it.
        if let last, focused?.id == last.id { return }

        let url = last.map(\.desktopURL) ?? app.newChatURL(folder: folder)
        guard let url, NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil,
              NSWorkspace.shared.open(url) else { return }
        picks[app] = ChatPick(id: last?.id, date: Date())
        if let last { model.markChatSeen(last.id, app: app) }
        ClaudeDock.shared.placeWhenReady()
    }

    private func dismiss(restoring: Bool = true) {
        guard openApp != nil else { return }
        // The area goes first, which closes the hole before the popup shrinks.
        isSettled = false
        if restoring, !wasDocked { ClaudeDock.shared.restore() }
        withAnimation(Self.spring) { openApp = nil }
    }

    private func applyDebugHook() {
        #if DEBUG
        guard let value = ProcessInfo.processInfo.environment["MACPULSE_CHAT_BUBBLE"] else { return }
        if let app = ChatApp(rawValue: value) { open(app) }
        #endif
    }
}

private struct ChatBubbleButton: View {
    let app: ChatApp
    let size: CGFloat
    let isOpen: Bool
    /// Off while the popup is open: it is a hole in the window, which would cut
    /// a tooltip drawn over it.
    let hasTooltip: Bool
    let action: () -> Void
    @State private var isHovered = false

    private var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil
    }

    private var title: String {
        if isOpen { return "Đóng \(app.title)" }
        return isInstalled ? app.title : "\(app.title) (chưa cài)"
    }

    var body: some View {
        if hasTooltip {
            button.tooltip(title)
        } else {
            button
        }
    }

    private var button: some View {
        Button(action: action) {
            ChatAppIcon(app: app, size: 30)
                .frame(width: size, height: size)
                .background(Theme.sidebarBackground, in: Circle())
                .background(Color.white.opacity(isHovered ? 0.16 : 0), in: Circle())
                .overlay(Circle().strokeBorder(
                    isOpen ? Theme.selection : Color.white.opacity(0.16), lineWidth: isOpen ? 2 : 1
                ))
                .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isInstalled)
        .opacity(isInstalled ? 1 : 0.45)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// Marks a part of the window that belongs to the chat popup.
private struct ChatArea: NSViewRepresentable {
    /// Called on a click in the window outside every such part.
    var onClickOutside: (() -> Void)?

    func makeNSView(context: Context) -> AreaView { AreaView() }

    func updateNSView(_ view: AreaView, context: Context) {
        view.onClickOutside = onClickOutside
    }

    static func dismantleNSView(_ view: AreaView, coordinator: ()) {
        view.stopWatching()
    }

    final class AreaView: NSView {
        var onClickOutside: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard window != nil else { return }
            // The click still does what it would have done.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            }
        }

        private func handle(_ event: NSEvent) {
            // Other windows, such as the list of chats, are not "outside".
            guard let onClickOutside, let window, event.window === window,
                  let content = window.contentView, !Self.contains(event.locationInWindow, in: content)
            else { return }
            onClickOutside()
        }

        private static func contains(_ point: CGPoint, in view: NSView) -> Bool {
            if view is AreaView { return view.bounds.contains(view.convert(point, from: nil)) }
            return view.subviews.contains { contains(point, in: $0) }
        }

        func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// Clicks go to what is drawn over it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
