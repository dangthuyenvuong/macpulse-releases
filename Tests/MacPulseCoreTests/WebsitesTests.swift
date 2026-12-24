import Foundation
import Testing
@testable import MacPulseCore

@Suite("Websites")
struct WebsitesTests {
    @Test("Typed addresses become web URLs only")
    func address() {
        #expect(WebsiteMetadata.url(from: " github.com ")?.absoluteString == "https://github.com")
        #expect(WebsiteMetadata.url(from: "http://localhost:3000")?.scheme == "http")
        for input in ["", "hello", "file:///etc/passwd", "javascript://a.b", "a b.com"] {
            #expect(WebsiteMetadata.url(from: input) == nil, "\(input)")
        }
    }

    @Test("Name and icon come from the page, with fallbacks")
    func metadata() {
        let url = URL(string: "https://www.example.com/a/page")!
        let html = """
        <head><title> Home &amp; more </title>
        <link rel="icon" href="small.png" sizes="16x16">
        <link rel='apple-touch-icon' href='/touch.png'></head>
        """
        #expect(WebsiteMetadata.name(html: html, url: url) == "Home & more")
        #expect(WebsiteMetadata.name(html: "<meta property=og:site_name content=Example>" + html, url: url)
            == "Example")
        #expect(WebsiteMetadata.name(html: "", url: url) == "example.com")
        #expect(WebsiteMetadata.iconURLs(html: html, url: url).map(\.absoluteString) == [
            "https://www.example.com/touch.png",
            "https://www.example.com/a/small.png",
            "https://www.example.com/favicon.ico",
        ])
    }
}

@Suite("Sign-in through the browser")
struct AppSignInTests {
    private let site = URL(string: "https://erp.example.com/projects")!

    private func google(_ redirect: String) -> URL {
        URL(string: "https://accounts.google.com/o/oauth2/v2/auth?client_id=a&state=xyz&redirect_uri=\(redirect)")!
    }

    @Test("The answer goes back to the site's callback with its own state")
    func flow() throws {
        let attempt = try #require(AppSignIn(google: google("https://erp.example.com/cb.html"), site: site))
        #expect(attempt.browserURL.absoluteString.contains("state=macpulse.xyz"))
        #expect(attempt.returnURL(from: URL(string: "macpulse://auth?code=c&state=macpulse.xyz")!)?.absoluteString
            == "https://erp.example.com/cb.html?code=c&state=xyz")
        #expect(attempt.returnURL(from: URL(string: "macpulse://auth?code=c&state=xyz")!) == nil)
        #expect(attempt.returnURL(from: URL(string: "https://auth?state=macpulse.xyz")!) == nil)
    }

    @Test("Only Google sign-ins that return to the same site are taken over")
    func refused() {
        #expect(AppSignIn(google: google("https://evil.example/cb"), site: site) == nil)
        #expect(AppSignIn(google: google("http://erp.example.com/cb"), site: site) == nil)
        #expect(AppSignIn(google: URL(string: "https://accounts.google.com/signin")!, site: site) == nil)
    }
}

@Suite("Restoring a website's page")
struct WebsiteRestoreTests {
    @Test("Only the site's own pages are reopened")
    func restorable() {
        let site = Website(name: "a", url: URL(string: "https://www.example.com/start")!)
        for page in ["https://www.example.com/a?b=1#c", "https://example.com/", "https://app.example.com/x"] {
            #expect(site.canRestore(URL(string: page)!), "\(page)")
        }
        for page in ["https://accounts.google.com/o", "https://notexample.com", "about:blank"] {
            #expect(!site.canRestore(URL(string: page)!), "\(page)")
        }
    }
}
