import Quartz
import SwiftUI

/// The Finder's Quick Look preview: images, PDF, audio, video and office files,
/// with the decoding done by macOS rather than held by the app.
struct FilePreviewView: NSViewRepresentable {
    let url: URL
    /// Changes when the file is rewritten, so the preview is read again.
    let modified: Date?

    final class Coordinator {
        var modified: Date?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.shouldCloseWithWindow = false
        view.autostarts = false
        view.previewItem = url as NSURL
        context.coordinator.modified = modified
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        guard context.coordinator.modified != modified else { return }
        context.coordinator.modified = modified
        view.refreshPreviewItem()
    }

    /// Frees the preview and stops playback when its tab goes away.
    static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) {
        view.close()
    }
}
