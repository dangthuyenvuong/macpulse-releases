import Foundation

/// Runs a website's own Google sign-in in the default browser.
///
/// The site starts an ordinary OAuth code flow in the web view. The app sends
/// Google's page to the browser with a marked `state`; the site's callback page,
/// seeing the mark, forwards the answer to `macpulse://auth`, and the app loads
/// that callback in the web view as if Google had sent it there. The PKCE
/// verifier never leaves the web view, so the code is useless anywhere else.
public struct AppSignIn: Sendable {
    public static let callbackScheme = "macpulse"
    static let mark = "macpulse."

    /// What the browser opens.
    public let browserURL: URL
    private let redirect: URL
    private let state: String

    /// Nil unless `url` is Google's sign-in that returns to `site` itself.
    public init?(google url: URL, site: URL) {
        guard url.scheme == "https", url.host?.lowercased() == "accounts.google.com",
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var items = parts.queryItems,
              let index = items.firstIndex(where: { $0.name == "state" }),
              let state = items[index].value, !state.isEmpty,
              let target = items.first(where: { $0.name == "redirect_uri" })?.value,
              let redirect = URL(string: target),
              redirect.host == site.host, redirect.port == site.port,
              redirect.scheme == "https" || (redirect.scheme == "http" && redirect.host == "localhost")
        else { return nil }
        items[index].value = Self.mark + state
        parts.queryItems = items
        guard let browserURL = parts.url else { return nil }
        self.browserURL = browserURL
        self.redirect = redirect
        self.state = state
    }

    /// The site's callback address for the web view, if the answer is for this attempt.
    public func returnURL(from callback: URL) -> URL? {
        guard callback.scheme == Self.callbackScheme, callback.host == "auth",
              var items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
              let index = items.firstIndex(where: { $0.name == "state" }),
              items[index].value == Self.mark + state,
              var parts = URLComponents(url: redirect, resolvingAgainstBaseURL: false)
        else { return nil }
        items[index].value = state
        parts.queryItems = items
        return parts.url
    }
}
