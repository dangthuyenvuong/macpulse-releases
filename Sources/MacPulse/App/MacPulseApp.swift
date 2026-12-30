import AppKit
import SwiftUI

@main
struct MacPulseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("MacPulse", id: "main") {
            RootView()
                .preferredColorScheme(.dark)
                .frame(minWidth: 980, minHeight: 700)
        }
        .defaultSize(width: 1180, height: 780)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Run") { RunProjectButton(model: .shared) }
            CommandGroup(before: .help) {
                Button("Phím tắt Dự án…") { ProjectsViewModel.shared.isShowingShortcuts = true }
                    .disabled(!ProjectsViewModel.shared.isOnScreen)
            }
            CommandGroup(after: .appInfo) {
                Button("Kiểm tra cập nhật…") { AppUpdater.shared.checkForUpdates() }
                    .disabled(!AppUpdater.shared.isEnabled)
                Toggle("Cài skill tạo công việc cho AI", isOn: Binding(
                    get: { TaskSkillSetting.shared.isOn },
                    set: { TaskSkillSetting.shared.set($0) }
                ))
            }
            CommandGroup(after: .newItem) {
                Button("Lưu") { ProjectsViewModel.shared.saveActiveFile() }
                    .keyboardShortcut("s")
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Coming back to the app brings all of its windows up, not only the one
    /// that was clicked, each keeping its place among the others.
    func applicationDidBecomeActive(_ notification: Notification) {
        let frontToBack = NSWindow.windowNumbers(options: []) ?? []
        for number in frontToBack.reversed() {
            guard let window = NSApp.window(withWindowNumber: number.intValue),
                  window.isVisible, window.parent == nil, window.level == .normal
            else { continue }
            window.orderFront(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
        AppStateController.shared.start()
        AppUpdater.shared.start()
        TaskSkillSetting.shared.start()

        #if DEBUG
        WindowSnapshot.install()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppStateController.shared.save()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        TerminalConfirmation.quit() ? .terminateNow : .terminateCancel
    }
}
