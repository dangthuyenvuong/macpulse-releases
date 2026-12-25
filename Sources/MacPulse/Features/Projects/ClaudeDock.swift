import AppKit
import ApplicationServices
import SwiftUI

/// Makes the Claude app look like part of this window by putting its window over
/// the right-hand area. It stays a separate window: macOS cannot nest one app
/// inside another. Moving it needs the Accessibility permission.
@MainActor
@Observable
final class ClaudeDock {
    static let shared = ClaudeDock()
    static let bundleID = "com.anthropic.claudefordesktop"

    /// Where the window should be, in screen coordinates; nil while not docking.
    @ObservationIgnored var target: CGRect? {
        didSet { if target != nil, target != oldValue { place() } }
    }
    /// Its frame before the first move, to give back when docking is turned off.
    @ObservationIgnored private var original: (position: CGPoint, size: CGSize)?
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// Why the window is not where it should be, shown in the panel.
    private(set) var problem: String?

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Shows the system's own request; only the user can grant it.
    static func requestPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private static var app: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    /// Brings Claude forward, starting it if needed, then puts it in place.
    func show() {
        if let app = Self.app {
            app.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) {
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
                if placed == 8 { return }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    @discardableResult
    private func place() -> Bool {
        #if DEBUG
        // A snapshot run must not move the user's windows.
        if ProcessInfo.processInfo.environment["MACPULSE_SNAPSHOT_PATH"] != nil { return false }
        #endif
        // Accessibility counts from the top of the main screen, AppKit from the bottom.
        guard let target, Self.isAllowed, let height = NSScreen.screens.first?.frame.height else { return false }
        guard let window = window() else {
            problem = "Chưa thấy cửa sổ Claude."
            return false
        }
        // A full screen window cannot be moved until it has left full screen.
        if value(window, "AXFullScreen") as? Bool == true {
            AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse)
            problem = "Đang đưa Claude ra khỏi chế độ toàn màn hình…"
            return false
        }
        if original == nil, let position = point(of: window), let size = size(of: window) {
            original = (position, size)
        }
        let position = CGPoint(x: target.minX, y: height - target.maxY)
        let error = set(window, position: position, size: target.size)
        problem = error == .success ? nil : "macOS không cho di chuyển cửa sổ (mã \(error.rawValue))."
        return error == .success
    }

    func restore() {
        retry?.cancel()
        target = nil
        if let original, let window = window() {
            set(window, position: original.position, size: original.size)
        }
        original = nil
    }

    private func window() -> AXUIElement? {
        guard let app = Self.app else { return nil }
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

/// The area the Claude window is laid over. What it shows is seen only while the
/// Claude window is elsewhere or behind this one.
struct ClaudeDockPanel: View {
    let onUndock: () -> Void
    @State private var isAllowed = ClaudeDock.isAllowed

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 28))
                .foregroundStyle(Theme.tertiaryText)
            Text(isAllowed
                ? "Cửa sổ Claude được đặt ở đây."
                : "Để đặt cửa sổ Claude vào đây, MacPulse cần quyền Trợ năng (Accessibility). Nếu MacPulse đã có trong danh sách, xoá bằng nút − rồi thêm lại.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            if let problem = ClaudeDock.shared.problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.yellow)
            }
            if isAllowed {
                DetailActionButton(title: "Hiện Claude", icon: "arrow.up.forward.app") {
                    ClaudeDock.shared.show()
                }
            } else {
                DetailActionButton(title: "Cấp quyền…", icon: "lock.open") {
                    ClaudeDock.requestPermission()
                }
            }
            DetailActionButton(title: "Tách cửa sổ", icon: "xmark", action: onUndock)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ScreenFrameReader())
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
        ClaudeDock.shared.target = nil
    }

    private final class ReaderView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(report), name: name, object: window)
            }
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        @objc private func report() {
            // A full screen window has its own space, which Claude is not on.
            guard let window, !window.styleMask.contains(.fullScreen), bounds.width > 1 else { return }
            ClaudeDock.shared.target = window.convertToScreen(convert(bounds, to: nil))
        }
    }
}
