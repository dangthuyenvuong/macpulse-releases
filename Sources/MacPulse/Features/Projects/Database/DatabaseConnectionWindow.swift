import AppKit
import MacPulseCore
import SwiftUI

/// The connection form in a window of its own: it blocks nothing and can be
/// moved anywhere, also outside the app's window.
@MainActor
enum DatabaseConnectionWindow {
    private static var panel: NSPanel?
    private static var projectID: UUID?

    static func show(projectID: UUID, editing: DatabaseConnection?, model: DatabaseModel) {
        close()
        let form = DatabaseConnectionForm(editing: editing, projectID: projectID, model: model) { close() }
        let controller = NSHostingController(rootView: form)
        // The window follows the step's size.
        controller.sizingOptions = [.preferredContentSize]
        let created = NSPanel(contentViewController: controller)
        created.title = editing == nil ? "Kết nối mới" : "Sửa kết nối"
        created.styleMask = [.titled, .closable]
        // Stays above the app while working in it, and steps aside with it.
        created.isFloatingPanel = true
        created.hidesOnDeactivate = true
        created.isReleasedWhenClosed = false
        created.center()
        panel = created
        self.projectID = projectID
        created.makeKeyAndOrderFront(nil)
    }

    /// Closes the form, or only the one of the given project.
    static func close(ifFor project: UUID? = nil) {
        guard project == nil || project == projectID else { return }
        panel?.close()
        // Releases the form, which cancels a running test.
        panel?.contentViewController = nil
        panel = nil
    }
}
