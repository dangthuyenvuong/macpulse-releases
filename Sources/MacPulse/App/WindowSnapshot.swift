#if DEBUG
import AppKit
import Foundation

/// Development-only hook used to inspect the rendered window without Screen
/// Recording permission. Activate with MACPULSE_SNAPSHOT_PATH=/path/to/file.png.
@MainActor
enum WindowSnapshot {
    static func install() {
        guard let path = ProcessInfo.processInfo.environment["MACPULSE_SNAPSHOT_PATH"] else {
            return
        }

        let delay = ProcessInfo.processInfo.environment["MACPULSE_SNAPSHOT_DELAY"]
            .flatMap(Double.init) ?? 2.5

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            capture(to: path)
            NSApp.terminate(nil)
        }
    }

    private static func capture(to path: String) {
        var window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible })
        // The connection form is a panel of its own.
        if ProcessInfo.processInfo.environment["MACPULSE_DATABASE_SHEET"] != nil {
            window = NSApp.windows.first { $0 is NSPanel && $0.isVisible } ?? window
        }
        // So is the list of chats in the chat popup.
        if ProcessInfo.processInfo.environment["MACPULSE_CHAT_BUBBLE_THREADS"] != nil {
            window = NSApp.windows.first { $0.className.contains("Popover") && $0.isVisible } ?? window
        }
        // So are the task dialog and the column settings.
        switch ProcessInfo.processInfo.environment["MACPULSE_BOARD_SCREEN"] {
        case "task":
            window = NSApp.windows.first { $0 is NSPanel && $0.isVisible } ?? window
        case "board", "members":
            window = window?.attachedSheet ?? window
        case "settings":
            window = NSApp.windows.first { $0.className.contains("Popover") && $0.isVisible } ?? window
        default:
            break
        }
        guard let window, let view = window.contentView
        else {
            return
        }

        let environment = ProcessInfo.processInfo.environment
        if let width = environment["MACPULSE_SNAPSHOT_WIDTH"].flatMap(Double.init),
           let height = environment["MACPULSE_SNAPSHOT_HEIGHT"].flatMap(Double.init),
           environment["MACPULSE_BOARD_SCREEN"].map({ !["task", "settings", "board", "members"].contains($0) }) ?? true {
            window.setContentSize(NSSize(width: width, height: height))
            window.layoutIfNeeded()
        }

        view.displayIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let representation = view.bitmapImageRepForCachingDisplay(in: bounds)
        else {
            return
        }

        view.cacheDisplay(in: bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            return
        }

        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
#endif
