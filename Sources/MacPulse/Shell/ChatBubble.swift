import AppKit
import MacPulseCore
import SwiftUI

/// The floating button that brings Claude or ChatGPT up over whatever screen is
/// open. The app's window is laid in a popup by `ClaudeDock`; no link is sent,
/// so it shows the chat it was on.
struct ChatBubble: View {
    /// Where the chat app is already part of the screen.
    let isHidden: Bool

    @State private var isMenuShown = false
    /// The app the popup is for; nil while it is closed.
    @State private var openApp: ChatApp?
    /// Set once the popup has stopped growing, so the window is laid on its final frame.
    @State private var isSettled = false
    /// Whether an app was docked before the popup, which then keeps it.
    @State private var wasDocked = false
    /// Kept while the popup is closed, so a new chat still reads as one.
    @State private var picks: [ChatApp: ChatPick] = [:]
    @State private var folders: [ChatApp: String] = [:]

    private static let size: CGFloat = 44
    private static let inset: CGFloat = 16
    private static let spring = Animation.spring(response: 0.32, dampingFraction: 0.74)
    /// Grows out of the bubble and shrinks back into it.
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
                            // Above the bubble: the window shows through the
                            // popup, and would cut anything drawn over it.
                            .padding(.bottom, Self.size + Self.inset + 10)
                            .transition(Self.bubbling)
                    }
                    bubbles
                        // A click here is for the bubble or a choice.
                        .background(ChatArea())
                        .padding(Self.inset)
                }
            }
        }
        .onChange(of: isHidden) { _, hidden in
            // The screen's own dock takes over, so nothing is given back.
            if hidden { dismiss(restoring: false) }
        }
        .task { applyDebugHook() }
    }

    /// The bubble, and beside it the apps to pick from while the pointer is there.
    private var bubbles: some View {
        HStack(spacing: 8) {
            if isMenuShown {
                ForEach(ChatApp.allCases, id: \.self) { app in
                    ChatBubbleChoice(app: app, isOpen: openApp == app) { open(app) }
                        .transition(Self.bubbling)
                }
            }
            Button {
                if openApp == nil {
                    withAnimation(Self.spring) { isMenuShown = true }
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: openApp == nil ? "bubble.left.and.bubble.right.fill" : "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: Self.size, height: Self.size)
                    .background(Theme.selection, in: Circle())
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(openApp == nil ? "Chat AI" : "Đóng chat AI")
        }
        // The gaps count too, or the menu would close on the way to a choice.
        .contentShape(Rectangle())
        .onHover { isInside in
            withAnimation(Self.spring) { isMenuShown = isInside }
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
                // Each app has its own lists.
                .id(app)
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

    private func open(_ app: ChatApp) {
        let dock = ClaudeDock.shared
        if openApp == nil {
            wasDocked = dock.hasDocked
            isSettled = false
        }
        dock.use(app)
        withAnimation(Self.spring) {
            openApp = app
            isMenuShown = false
        }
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
        }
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
        if let app = ChatApp(rawValue: value) {
            open(app)
        } else if value == "menu" {
            isMenuShown = true
        }
        #endif
    }
}

/// The installed app's own icon.
private struct ChatAppIcon: View {
    let app: ChatApp

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
        if let image = AppIconCache.shared.icon(for: url?.path) {
            Image(nsImage: image)
                .resizable()
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: "app.dashed")
                .frame(width: 18, height: 18)
        }
    }
}

private struct ChatBubbleChoice: View {
    let app: ChatApp
    let isOpen: Bool
    let action: () -> Void
    @State private var isHovered = false

    private var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ChatAppIcon(app: app)
                Text(isInstalled ? app.title : "\(app.title) (chưa cài)")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Theme.sidebarBackground, in: Capsule())
            .background(Color.white.opacity(isHovered || isOpen ? 0.12 : 0), in: Capsule())
            .overlay(Capsule().strokeBorder(isOpen ? Theme.selection : Color.white.opacity(0.16)))
            .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isInstalled)
        .onHover { isHovered = $0 }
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
