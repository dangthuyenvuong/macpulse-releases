import AppKit
import MacPulseCore
import Observation
import WebKit

/// One web view and what the app needs to know about it.
@MainActor
@Observable
final class WebPage: NSObject {
    private(set) var address: URL
    private(set) var failure: String?

    /// Sends Google sign-in to the browser; only for sites that support it.
    @ObservationIgnored var usesBrowserSignIn = false
    @ObservationIgnored private var signIn: BrowserSignInSession?
    @ObservationIgnored let view: BrowserWebView
    @ObservationIgnored private let home: URL
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private var popups: [WebPopup] = []

    init(url: URL, restoring last: URL? = nil) {
        home = url
        address = last ?? url
        let configuration = WKWebViewConfiguration()
        // Many sites turn away a web view that does not say which browser it is.
        configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        view = BrowserWebView(frame: .zero, configuration: configuration)
        super.init()
        view.onReload = { [weak self] fromOrigin in self?.reload(fromOrigin: fromOrigin) }
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        observation = view.observe(\.url) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.address = self.view.url ?? self.address
            }
        }
        view.load(URLRequest(url: address))
    }

    func reload(fromOrigin: Bool = false) {
        failure = nil
        if view.url == nil {
            view.load(URLRequest(url: address))
        } else if fromOrigin {
            view.reloadFromOrigin()
        } else {
            view.reload()
        }
    }

    /// Sends the site's Google sign-in to the default browser. The answer is
    /// loaded in `webView`, the one that asked, so a popup still has its opener.
    private func takesOver(_ url: URL, in webView: WKWebView) -> Bool {
        guard usesBrowserSignIn, let attempt = AppSignIn(google: url, site: home),
              let window = view.window ?? NSApp.mainWindow
        else { return false }
        // A second request while one is open is only swallowed.
        guard signIn == nil else { return true }

        let popup = popups.first { $0.view === webView }
        popup?.window.orderOut(nil)
        let session = BrowserSignInSession(anchor: window)
        signIn = session
        session.start(attempt.browserURL) { [weak self] callback, message in
            guard let self else { return }
            signIn = nil
            if let target = callback.flatMap(attempt.returnURL) {
                webView.load(URLRequest(url: target))
                return
            }
            // Closing the popup tells the page that sign-in was abandoned.
            if webView !== view { webViewDidClose(webView) }
            if callback != nil {
                failure = "Trang trả về kết quả đăng nhập không hợp lệ."
            } else {
                failure = message
            }
        }
        return true
    }

    func close() {
        signIn?.cancel()
        popups.forEach { $0.window.close() }
        popups = []
        view.stopLoading()
        view.load(URLRequest(url: URL(string: "about:blank")!))
    }

    private func show(_ error: Error) {
        // A cancelled load is only the next one taking over.
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        failure = error.localizedDescription
    }
}

extension WebPage: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        // Frames inside the page, such as Google's sign-in button, stay.
        if action.targetFrame?.isMainFrame != false, takesOver(url, in: webView) {
            return .cancel
        }
        if ["http", "https", "about", "blob", "data"].contains(scheme) { return .allow }
        // Only a link the user clicked may open another app, and only for these.
        if ["mailto", "tel"].contains(scheme), action.navigationType == .linkActivated {
            NSWorkspace.shared.open(url)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView === view { failure = nil }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === view { show(error) }
    }

    /// Pages that open a window, often to sign in, get a real one.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let popup = WebPopup(configuration: configuration)
        popup.view.uiDelegate = self
        popup.view.navigationDelegate = self
        if signIn == nil { popups.removeAll { !$0.window.isVisible } }
        popups.append(popup)
        popup.window.makeKeyAndOrderFront(nil)
        return popup.view
    }

    func webViewDidClose(_ webView: WKWebView) {
        popups.first { $0.view === webView }?.window.close()
        popups.removeAll { $0.view === webView }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = panel(message, from: frame, buttons: ["OK"])
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        panel(message, from: frame, buttons: ["OK", "Hủy"]) == .alertFirstButtonReturn
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return panel.runModal() == .OK ? panel.urls : nil
    }

    /// The app declares no camera or microphone use.
    func webView(
        _ webView: WKWebView,
        decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo,
        type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }

    private func panel(_ message: String, from frame: WKFrameInfo, buttons: [String]) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        // Naming the site keeps its text from passing as the app's own.
        alert.messageText = "\(frame.securityOrigin.host) nói:"
        alert.informativeText = message
        buttons.forEach { alert.addButton(withTitle: $0) }
        return alert.runModal()
    }
}

@MainActor
private final class WebPopup {
    let view: BrowserWebView
    let window: NSWindow
    private var observation: NSKeyValueObservation?

    init(configuration: WKWebViewConfiguration) {
        view = BrowserWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 720), configuration: configuration)
        window = NSWindow(
            contentRect: view.frame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.onReload = { [weak view] fromOrigin in
            _ = fromOrigin ? view?.reloadFromOrigin() : view?.reload()
        }
        window.center()
        // The title shows where a password would be typed.
        observation = view.observe(\.url) { [weak window] view, _ in
            MainActor.assumeIsolated { window?.title = view.url?.host ?? "" }
        }
    }
}

/// A web view with a browser's reload keys: ⌘R, F5, and ⇧⌘R past the cache.
/// Handled here, so they work wherever the focus is in the window.
final class BrowserWebView: WKWebView {
    var onReload: ((_ fromOrigin: Bool) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let isR = event.charactersIgnoringModifiers?.lowercased() == "r"
        let isF5 = event.specialKey == .f5 && modifiers.isEmpty
        guard isF5 || (isR && (modifiers == .command || modifiers == [.command, .shift])) else {
            return super.performKeyEquivalent(with: event)
        }
        onReload?(modifiers.contains(.shift))
        return true
    }

    /// F5 has no modifier, so it arrives as an ordinary key.
    override func keyDown(with event: NSEvent) {
        if !performKeyEquivalent(with: event) { super.keyDown(with: event) }
    }
}
