import AppKit
import SwiftUI

/// Where an editor was: what was selected and how far it was scrolled.
struct EditorPosition {
    var selection: NSRange
    var origin: CGPoint
}

/// Keeps an editor's place while another file or project is shown.
struct EditorMemory {
    let load: @MainActor () -> EditorPosition?
    let save: @MainActor (EditorPosition) -> Void

    @MainActor
    func keep(_ scrollView: NSScrollView) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        save(EditorPosition(selection: textView.selectedRange(), origin: scrollView.contentView.bounds.origin))
    }

    /// Once the view has its size; before that there is nowhere to scroll to.
    @MainActor
    func restore(_ scrollView: NSScrollView) {
        guard let position = load() else { return }
        DispatchQueue.main.async { [weak scrollView] in
            guard let scrollView, let textView = scrollView.documentView as? NSTextView,
                  let container = textView.textContainer else { return }
            textView.layoutManager?.ensureLayout(for: container)
            // The file may have become shorter since.
            let length = textView.string.utf16.count
            let start = min(position.selection.location, length)
            textView.setSelectedRange(NSRange(location: start, length: min(position.selection.length, length - start)))
            scrollView.contentView.scroll(to: position.origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }
}

/// Remembers how far a SwiftUI scroll view was scrolled, under a name. It goes
/// behind the scrolled content; a new name puts the view where that one was.
struct ScrollMemory: NSViewRepresentable {
    let key: String
    let model: ProjectsViewModel

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        view.model = model
        view.key = key
    }

    final class Probe: NSView {
        weak var model: ProjectsViewModel?
        private var observer: (any NSObjectProtocol)?
        private var pending: Task<Void, Never>?

        var key = "" {
            didSet { if key != oldValue { restore() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard window != nil, let scrollView = enclosingScrollView else { return }
            // Only what the user scrolls: content that shrinks moves the view too.
            observer = NotificationCenter.default.addObserver(
                forName: NSScrollView.didLiveScrollNotification, object: scrollView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let clip = self.enclosingScrollView?.contentView else { return }
                    self.pending?.cancel()
                    self.model?.scrollOffsets[self.key] = clip.bounds.origin.y
                }
            }
            restore()
        }

        private func restore() {
            pending?.cancel()
            guard window != nil, let target = model?.scrollOffsets[key] else { return }
            // Rows are read and laid out over a few moments.
            pending = Task { [weak self] in
                for delay in [0, 50, 150, 300, 600] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled, let scrollView = self?.enclosingScrollView,
                          let height = scrollView.documentView?.frame.height else { return }
                    let clip = scrollView.contentView
                    let y = min(target, max(0, height - clip.bounds.height))
                    clip.scroll(to: CGPoint(x: clip.bounds.origin.x, y: y))
                    scrollView.reflectScrolledClipView(clip)
                }
            }
        }
    }
}
