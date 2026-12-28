import AppKit
import ApplicationServices
import MacPulseCore
import SwiftUI

/// Makes the Claude or ChatGPT app look like part of this window by putting its window over
/// the right-hand area. It stays a separate window: macOS cannot nest one app
/// inside another. Moving it needs the Accessibility permission. So that this
/// window does not hide it when in front, the area becomes a hole in the window
/// while Claude is right behind: it shows through and takes the clicks.
@MainActor
@Observable
final class ClaudeDock {
    static let shared = ClaudeDock()
    /// The app being docked.
    private(set) var targetApp: ChatApp = .claude

    /// Where the window should be, in screen coordinates; nil while not docking.
    @ObservationIgnored var target: CGRect? {
        didSet {
            guard let target, target != oldValue else { return }
            // Only moved: a full placement asks too much of the app to keep up.
            if let mover, target.size == oldValue?.size, let position = position(of: target) {
                mover.move(to: position)
            } else {
                place()
            }
        }
    }
    @ObservationIgnored private var mover: WindowMover?
    /// While this window is dragged, Claude trails it a little.
    @ObservationIgnored private var isDragging = false
    /// What was changed in an app, to give back when docking is turned off.
    private struct Docked {
        let pid: pid_t
        /// Its window's frame before the first move.
        var original: (position: CGPoint, size: CGSize)?
        /// Closing its side columns, done once per docking so that one the
        /// user opens again stays open.
        var panels: Task<ClaudePanels.Hidden, Never>?
    }
    /// Every app docked so far: one stays in place while the other is listed,
    /// so that going back and forth moves nothing.
    @ObservationIgnored private var docked: [ChatApp: Docked] = [:]
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// Why the window is not where it should be, shown in the panel.
    private(set) var problem: String?

    /// The view the window is laid over; nil while not docking.
    @ObservationIgnored weak var area: NSView? {
        didSet { if area !== oldValue { watchArea() } }
    }
    /// Something of this app lies over the area, so it must not be a hole.
    @ObservationIgnored var isCovered = false {
        didSet { updateHole() }
    }
    @ObservationIgnored private var holeWatch: Task<Void, Never>?
    @ObservationIgnored private var pointerWatch: Task<Void, Never>?
    @ObservationIgnored private var hole: (window: NSWindow, rect: CGRect, bounds: CGRect, color: NSColor?)?
    @ObservationIgnored private var lastRaise = Date.distantPast
    @ObservationIgnored private var keyboardWatch: Task<Void, Never>?

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { ClaudeDock.shared.bringClaudeUp() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            MainActor.assumeIsolated {
                guard id == ClaudeDock.shared.targetApp.bundleID else { return }
                ClaudeDock.shared.bringSelfUnder()
            }
        }
    }

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Shows the system's own request and its settings page; only the user can
    /// grant it. macOS asks once per app: an entry left switched off, or made by
    /// another signature, silences the request, so this app's own entry is
    /// removed first. The page is opened too, in case no request appears.
    static func requestPermission() {
        guard !isAllowed, let id = Bundle.main.bundleIdentifier else { return }
        Task {
            await Task.detached {
                let reset = Process()
                reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                reset.arguments = ["reset", "Accessibility", id]
                guard (try? reset.run()) != nil else { return }
                reset.waitUntilExit()
            }.value
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private static func running(_ app: ChatApp) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
    }

    private var app: NSRunningApplication? { Self.running(targetApp) }

    static func isRunning(_ app: ChatApp) -> Bool { running(app) != nil }

    /// Docks another app over the one before, which stays where it is, behind.
    /// Whether this app's window is the one laid over the dock area.
    func isShowing(_ app: ChatApp) -> Bool { targetApp == app && docked[app] != nil }

    /// Whether any app has been moved and not yet given back.
    var hasDocked: Bool { !docked.isEmpty }

    func use(_ newApp: ChatApp) {
        guard newApp != targetApp else { return }
        retry?.cancel()
        // A move still on its way belongs to the app before.
        mover?.wait()
        mover = nil
        targetApp = newApp
        problem = nil
        closeHole()
        // One not yet running is started by its "show" button or a chat.
        guard target != nil, let pid = app?.processIdentifier else { return }
        place()
        // Over the other app, with this window kept in front.
        if Self.isAllowed { raise(pid, then: getpid()) }
        placeWhenReady()
    }

    /// Brings the app forward, starting it if needed, then puts it in place.
    func show() {
        #if DEBUG
        // Nor bring them forward.
        if ProcessInfo.processInfo.environment["MACPULSE_SNAPSHOT_PATH"] != nil { return }
        #endif
        if let app {
            app.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: targetApp.bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        placeWhenReady()
    }

    /// A starting app takes a while to have a window, and one opening a chat may
    /// move it afterwards, so it is placed again for a few seconds.
    func placeWhenReady() {
        retry?.cancel()
        retry = Task { [weak self] in
            var placed = 0
            for _ in 0..<40 {
                guard let self, !Task.isCancelled, target != nil else { return }
                if place() { placed += 1 }
                if placed == 8 { return closePanels() }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Opening a chat in ChatGPT can bring its side columns back, so they are
    /// closed again each time it has been put in place.
    private func closePanels() {
        guard targetApp == .codex, let earlier = docked[.codex]?.panels, let pid = app?.processIdentifier
        else { return }
        docked[.codex]?.panels = Task.detached {
            var hidden = await earlier.value
            hidden.add(await ClaudePanels.hide(.codex, pid: pid))
            return hidden
        }
    }

    @discardableResult
    private func place() -> Bool {
        #if DEBUG
        // A snapshot run must not move the user's windows.
        if ProcessInfo.processInfo.environment["MACPULSE_SNAPSHOT_PATH"] != nil { return false }
        #endif
        guard let target, Self.isAllowed, let position = position(of: target) else { return false }
        guard let pid = app?.processIdentifier, let window = window(of: targetApp) else {
            problem = "Chưa thấy cửa sổ \(targetApp.appName)."
            return false
        }
        // A full screen window cannot be moved until it has left full screen.
        if value(window, "AXFullScreen") as? Bool == true {
            AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse)
            problem = "Đang đưa \(targetApp.appName) ra khỏi chế độ toàn màn hình…"
            return false
        }
        // One started again since has nothing left to give back.
        var state = docked[targetApp].flatMap { $0.pid == pid ? $0 : nil } ?? Docked(pid: pid)
        if state.original == nil, let position = point(of: window), let size = size(of: window) {
            state.original = (position, size)
        }
        let error = set(window, position: position, size: target.size)
        problem = error == .success ? nil : "macOS không cho di chuyển cửa sổ (mã \(error.rawValue))."
        mover = error == .success ? WindowMover(window) : nil
        if error == .success, state.panels == nil {
            let docking = targetApp
            state.panels = Task.detached { await ClaudePanels.hide(docking, pid: pid) }
        }
        docked[targetApp] = state
        placeOthers(position: position, size: target.size)
        return error == .success
    }

    /// The apps behind go along, or they would be left showing where this
    /// window was.
    private func placeOthers(position: CGPoint, size: CGSize) {
        for other in docked.keys where other != targetApp {
            guard let window = window(of: other), value(window, "AXFullScreen") as? Bool != true,
                  point(of: window) != position || self.size(of: window) != size
            else { continue }
            set(window, position: position, size: size)
        }
    }

    /// Accessibility counts from the top of the main screen, AppKit from the bottom.
    private func position(of target: CGRect) -> CGPoint? {
        NSScreen.screens.first.map { CGPoint(x: target.minX, y: $0.frame.height - target.maxY) }
    }

    func beginDrag() {
        isDragging = true
    }

    /// Puts it exactly in place once the mouse is let go.
    func endDrag() {
        isDragging = false
        mover?.wait()
        place()
        updateHole()
    }

    /// Gives every app its window and side columns back.
    func restore() {
        retry?.cancel()
        target = nil
        // A move still on its way must not undo the restore.
        mover?.wait()
        mover = nil
        for (chat, state) in docked {
            guard Self.running(chat)?.processIdentifier == state.pid else { continue }
            if let original = state.original, let window = window(of: chat) {
                set(window, position: original.position, size: original.size)
            }
            if let panels = state.panels {
                panels.cancel()
                let pid = state.pid
                Task.detached { await ClaudePanels.show(panels.value, of: chat, pid: pid) }
            }
        }
        docked = [:]
    }

    // MARK: - The hole

    /// Windows of other apps come and go without telling, so it looks again.
    private func watchArea() {
        holeWatch?.cancel()
        guard area != nil else { return closeHole() }
        holeWatch = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateHole()
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    func updateHole() {
        // It moves with the window, and reopening it at every lag would flicker.
        if isDragging { return }
        guard !isCovered, Self.isAllowed,
              let area, let window = area.window, !window.styleMask.contains(.fullScreen),
              let content = window.contentView,
              let pid = app?.processIdentifier,
              let screen = screenRect(of: area)
        else { return closeHole() }
        // A hole shows whatever is behind, so that has to be Claude, all of it.
        let others = otherWindows(over: screen)
        guard others.first?.pid == pid,
              others.contains(where: { $0.pid == pid && $0.bounds.insetBy(dx: -4, dy: -4).contains(screen) })
        else { return closeHole() }

        let rect = area.convert(area.bounds, to: content)
        if let hole, hole.window === window, hole.rect == rect, hole.bounds == content.bounds { return }
        let color = hole?.color ?? window.backgroundColor
        content.wantsLayer = true
        let path = CGMutablePath()
        path.addRect(content.bounds)
        path.addRect(rect)
        let mask = CAShapeLayer()
        mask.frame = content.bounds
        mask.path = path
        mask.fillRule = .evenOdd
        content.layer?.mask = mask
        window.isOpaque = false
        window.backgroundColor = .clear
        window.invalidateShadow()
        hole = (window, rect, content.bounds, color)
        watchPointer()
    }

    /// Being see-through does not reliably let clicks pass, so the whole window
    /// ignores the mouse for as long as the pointer is over the hole.
    private func watchPointer() {
        guard pointerWatch == nil else { return }
        pointerWatch = Task { [weak self] in
            while !Task.isCancelled {
                self?.followPointer()
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    private func followPointer() {
        // Not in the middle of a drag, which belongs to where it started.
        guard NSEvent.pressedMouseButtons == 0, let hole, let content = hole.window.contentView else { return }
        let inWindow = hole.window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let isOverHole = hole.rect.contains(content.convert(inWindow, from: nil))
        if hole.window.ignoresMouseEvents != isOverHole { hole.window.ignoresMouseEvents = isOverHole }
    }

    private func closeHole() {
        guard let hole else { return }
        pointerWatch?.cancel()
        pointerWatch = nil
        hole.window.ignoresMouseEvents = false
        hole.window.contentView?.layer?.mask = nil
        hole.window.isOpaque = true
        hole.window.backgroundColor = hole.color
        hole.window.invalidateShadow()
        self.hole = nil
    }

    /// Coming from a third app leaves its window between this one and Claude's,
    /// so Claude is brought up first and this app put back in front of it.
    private func bringClaudeUp() {
        guard !isCovered, Self.isAllowed, Date().timeIntervalSince(lastRaise) > 2,
              let area, let screen = screenRect(of: area),
              let pid = app?.processIdentifier
        else { return }
        let others = otherWindows(over: screen)
        guard others.first?.pid != pid, others.contains(where: { $0.pid == pid }) else { return }
        raise(pid, then: getpid())
    }

    /// Coming to the docked Claude from another app, by its window, the Dock or
    /// the app switcher, brings only Claude up, so this window is brought up
    /// right behind it, with its tools around it.
    private func bringSelfUnder() {
        Task {
            // Not in the middle of a click or a drag inside Claude.
            while NSEvent.pressedMouseButtons != 0 {
                try? await Task.sleep(for: .milliseconds(50))
            }
            // A window that was hidden or minimized takes a moment to be back.
            for _ in 0..<8 {
                guard Self.isAllowed, Date().timeIntervalSince(lastRaise) > 2, !NSApp.isHidden,
                      let area, let window = area.window, !window.isMiniaturized,
                      let screen = screenRect(of: area), let frame = screenRect(of: window),
                      let app, app.isActive
                else { return }
                let pid = app.processIdentifier
                // Only where Claude is docked: one moved elsewhere is on its own.
                let isDocked = otherWindows(over: screen).contains {
                    $0.pid == pid && $0.bounds.insetBy(dx: -4, dy: -4).contains(screen)
                }
                if isDocked, window.isOnActiveSpace {
                    // Nothing to do if this window is already the next one below.
                    let below = windows(over: frame).drop { $0.pid != pid }.first { $0.pid != pid }
                    if below?.pid != getpid() { raise(getpid(), then: pid) }
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    /// A chat opened without being asked for, as on picking another project,
    /// must not take the keyboard: the next shortcut would go to the chat app.
    /// The apps bring themselves forward on a link, so for a moment after one
    /// this app takes its place back.
    func keepKeyboard(from chat: ChatApp) {
        keyboardWatch?.cancel()
        guard NSApp.isActive else { return }
        let start = Date()
        keyboardWatch = Task { [weak self] in
            for _ in 0..<30 {
                guard let self, !Task.isCancelled else { return }
                // A click since then is the user going there.
                let sinceClick = CGEventSource.secondsSinceLastEventType(
                    .combinedSessionState, eventType: .leftMouseDown
                )
                if sinceClick < Date().timeIntervalSince(start) { return }
                // Also keeps this window from being tucked back under the app.
                lastRaise = Date()
                if Self.running(chat)?.isActive == true { takeKeyboard() }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func takeKeyboard() {
        guard Self.isAllowed else { return NSApp.activate(ignoringOtherApps: true) }
        // Off the main actor: a request to this app is answered by this app itself.
        Task.detached {
            let app = AXUIElementCreateApplication(getpid())
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }

    /// Brings one app forward and then another over it.
    private func raise(_ first: pid_t, then second: pid_t) {
        // Also keeps the activations this causes from answering each other.
        lastRaise = Date()
        // Off the main actor: a request to this app is answered by this app itself.
        Task.detached {
            func bringForward(_ pid: pid_t) {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.5)
                AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
            bringForward(first)
            try? await Task.sleep(for: .milliseconds(150))
            bringForward(second)
        }
    }

    /// In the coordinates windows are listed in: from the top of the main screen.
    private func screenRect(of view: NSView) -> CGRect? {
        guard let window = view.window else { return nil }
        return listed(window.convertToScreen(view.convert(view.bounds, to: nil)))
    }

    private func screenRect(of window: NSWindow) -> CGRect? {
        listed(window.frame)
    }

    private func listed(_ rect: CGRect) -> CGRect? {
        guard let height = NSScreen.screens.first?.frame.height else { return nil }
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Ordinary windows of other apps over a part of the screen, front first.
    private func otherWindows(over rect: CGRect) -> [(pid: pid_t, bounds: CGRect)] {
        windows(over: rect).filter { $0.pid != getpid() }
    }

    /// The same, with this app's windows.
    private func windows(over rect: CGRect) -> [(pid: pid_t, bounds: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0,
                  info[kCGWindowAlpha as String] as? Double ?? 1 > 0.05,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.intersects(rect)
            else { return nil }
            return (pid, bounds)
        }
    }

    private func window(of chat: ChatApp) -> AXUIElement? {
        guard let app = Self.running(chat) else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        if let main = value(element, kAXMainWindowAttribute), CFGetTypeID(main) == AXUIElementGetTypeID() {
            return (main as! AXUIElement)
        }
        // Not a small popover or panel: the largest one.
        return (value(element, kAXWindowsAttribute) as? [AXUIElement])?.max {
            area($0) < area($1)
        }
    }

    private func area(_ window: AXUIElement) -> CGFloat {
        size(of: window).map { $0.width * $0.height } ?? 0
    }

    private func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }

    private func point(of window: AXUIElement) -> CGPoint? {
        guard let raw = value(window, kAXPositionAttribute) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }

    private func size(of window: AXUIElement) -> CGSize? {
        guard let raw = value(window, kAXSizeAttribute) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(raw as! AXValue, .cgSize, &size) ? size : nil
    }

    /// Position twice: moving to another screen first lets the new size fit there.
    @discardableResult
    private func set(_ window: AXUIElement, position: CGPoint, size: CGSize) -> AXError {
        var position = position
        var size = size
        guard let point = AXValueCreate(.cgPoint, &position), let extent = AXValueCreate(.cgSize, &size)
        else { return .failure }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, point)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, point)
    }
}

/// Moves a window of another app away from the main thread, always to the latest
/// position asked for, so that a slow answer never leaves a queue of old ones.
private final class WindowMover: @unchecked Sendable {
    private let window: AXUIElement
    private let queue = DispatchQueue(label: "claude.dock", qos: .userInteractive)
    private let lock = NSLock()
    private var next: CGPoint?

    init(_ window: AXUIElement) {
        self.window = window
    }

    func move(to position: CGPoint) {
        let isIdle = lock.withLock {
            defer { next = position }
            return next == nil
        }
        guard isIdle else { return }
        queue.async { [self] in
            guard var position = lock.withLock({ defer { next = nil }; return next }),
                  let value = AXValueCreate(.cgPoint, &position)
            else { return }
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
    }

    /// Returns once nothing is on its way.
    func wait() {
        queue.sync {}
    }
}

/// The area the Claude window is laid over. What it shows is seen only while the
/// Claude window is elsewhere or behind this one.
struct ClaudeDockPanel: View {
    let app: ChatApp
    var undockTitle = "Tách cửa sổ"
    let onUndock: () -> Void
    @State private var isAllowed = ClaudeDock.isAllowed

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 28))
                .foregroundStyle(Theme.tertiaryText)
            Text(isAllowed
                ? "Cửa sổ \(app.appName) được đặt ở đây."
                : "Để đặt cửa sổ \(app.appName) vào đây, MacPulse cần quyền Trợ năng (Accessibility). Bấm “Cấp quyền…” rồi bật MacPulse trong danh sách vừa mở.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            if let problem = ClaudeDock.shared.problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.yellow)
            }
            if isAllowed {
                DetailActionButton(title: "Hiện \(app.appName)", icon: "arrow.up.forward.app") {
                    ClaudeDock.shared.show()
                }
            } else {
                DetailActionButton(title: "Cấp quyền…", icon: "lock.open") {
                    ClaudeDock.requestPermission()
                }
            }
            DetailActionButton(title: undockTitle, icon: "xmark", action: onUndock)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ScreenFrameReader())
        .onAppear { ClaudeDock.shared.use(app) }
        .task {
            while !isAllowed, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                isAllowed = ClaudeDock.isAllowed
                if isAllowed { ClaudeDock.shared.show() }
            }
        }
    }
}

/// Tells the dock where this area is on screen, as the window moves and resizes.
private struct ScreenFrameReader: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ReaderView() }
    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        // Another dock area may have taken over before this one is gone.
        guard ClaudeDock.shared.area === view || ClaudeDock.shared.area == nil else { return }
        ClaudeDock.shared.target = nil
        ClaudeDock.shared.area = nil
    }

    private final class ReaderView: NSView {
        private var dragTimer: Timer?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(report), name: name, object: window)
            }
            NotificationCenter.default.addObserver(
                self, selector: #selector(drag), name: NSWindow.willMoveNotification, object: window
            )
            report()
        }

        /// Move notifications come too far apart to follow a drag, so the
        /// frame is read at a steady rate until the mouse is let go.
        @objc private func drag() {
            guard dragTimer == nil else { return }
            ClaudeDock.shared.beginDrag()
            let timer = Timer(
                timeInterval: 1.0 / 120, target: self, selector: #selector(follow), userInfo: nil, repeats: true
            )
            RunLoop.main.add(timer, forMode: .common)
            dragTimer = timer
        }

        @objc private func follow() {
            report()
            guard NSEvent.pressedMouseButtons & 1 == 0 || window == nil else { return }
            dragTimer?.invalidate()
            dragTimer = nil
            ClaudeDock.shared.endDrag()
        }

        override func layout() {
            super.layout()
            report()
        }

        /// Resizing the terminal below changes this area but not the window.
        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            // Once the views around it have moved too.
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        @objc private func report() {
            // A full screen window has its own space, which Claude is not on.
            guard let window, !window.styleMask.contains(.fullScreen), bounds.width > 1 else { return }
            ClaudeDock.shared.target = window.convertToScreen(convert(bounds, to: nil))
            ClaudeDock.shared.area = self
            ClaudeDock.shared.updateHole()
        }
    }
}
