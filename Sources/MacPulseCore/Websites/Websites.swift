import Foundation

/// A web page pinned to the application rail.
public struct Website: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var url: URL
    /// PNG data of the site's icon, when it had one.
    public var icon: Data?
    /// The user's own site, which implements `AppSignIn`.
    public var browserSignIn: Bool?

    public init(
        id: UUID = UUID(), name: String, url: URL, icon: Data? = nil, browserSignIn: Bool? = nil
    ) {
        self.browserSignIn = browserSignIn
        self.id = id
        self.name = name
        self.url = url
        self.icon = icon
    }
}

extension Website {
    /// The ready-made work management app offered in the rail's "+" menu.
    public static let workManagement = Website(
        name: "Quản lý công việc",
        url: URL(string: "https://erp.spacedev.vn/")!,
        browserSignIn: true
    )
}

public struct WebsiteStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = WebsiteStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacPulse/websites.json")
    }

    /// Throws for a file that exists but cannot be read, so it is not overwritten.
    public func load() throws -> [Website] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        return try JSONDecoder().decode([Website].self, from: Data(contentsOf: fileURL))
    }

    public func save(_ websites: [Website]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(websites).write(to: fileURL, options: .atomic)
    }
}

extension Website {
    /// Whether a page is worth reopening at the next launch: one of the site's
    /// own, not a sign-in or other page it passed through elsewhere.
    public func canRestore(_ page: URL) -> Bool {
        guard ["http", "https"].contains(page.scheme?.lowercased()),
              let host = page.host?.lowercased(), let home = url.host?.lowercased()
        else { return false }
        let base = home.hasPrefix("www.") ? String(home.dropFirst(4)) : home
        return host == base || host.hasSuffix("." + base)
    }
}

/// Reading what a site calls itself and which icon it offers.
public enum WebsiteMetadata {
    /// Accepts what people type, such as `github.com`. Only web addresses pass.
    public static func url(from input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full),
              ["http", "https"].contains(url.scheme?.lowercased()),
              let host = url.host, host.contains(".") || host == "localhost"
        else { return nil }
        return url
    }

    /// The site's own name, else its page title, else its host.
    public static func name(html: String, url: URL) -> String {
        let tags = tags("meta", in: html)
        for key in ["og:site_name", "application-name", "apple-mobile-web-app-title"] {
            let tag = tags.first { ($0["property"] ?? $0["name"])?.lowercased() == key }
            if let content = tag?["content"].map(clean), !content.isEmpty { return content }
        }
        if let open = html.range(of: "<title[^>]*>", options: [.regularExpression, .caseInsensitive]),
           let close = html.range(of: "</title>", options: .caseInsensitive, range: open.upperBound..<html.endIndex) {
            let title = clean(String(html[open.upperBound..<close.lowerBound]))
            if !title.isEmpty { return String(title.prefix(60)) }
        }
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Icon addresses to try, best first.
    public static func iconURLs(html: String, url: URL) -> [URL] {
        var found: [(url: URL, score: Int)] = []
        for tag in tags("link", in: html) {
            let relation = tag["rel"]?.lowercased() ?? ""
            guard relation.contains("icon"), !relation.contains("mask-icon"),
                  let href = tag["href"].map(clean),
                  let icon = URL(string: href, relativeTo: url)?.absoluteURL,
                  ["http", "https"].contains(icon.scheme?.lowercased())
            else { continue }
            let size = Int(tag["sizes"]?.split(separator: "x").first ?? "") ?? 0
            let touch = relation.contains("apple-touch-icon") ? 180 : 16
            found.append((icon, size > 0 ? size : touch))
        }
        var result = found.sorted { $0.score > $1.score }.map(\.url)
        if let fallback = URL(string: "/favicon.ico", relativeTo: url)?.absoluteURL {
            result.append(fallback)
        }
        return result
    }

    private static func tags(_ name: String, in html: String) -> [[String: String]] {
        guard let tag = try? NSRegularExpression(pattern: "<\(name)\\b[^>]*>", options: .caseInsensitive),
              let attribute = try? NSRegularExpression(
                  pattern: "([a-zA-Z:-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))"
              )
        else { return [] }
        let source = html as NSString
        return tag.matches(in: html, range: NSRange(location: 0, length: source.length)).prefix(200).map {
            let text = source.substring(with: $0.range) as NSString
            var result: [String: String] = [:]
            for match in attribute.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
                guard let value = (2...4).map(match.range(at:)).first(where: { $0.location != NSNotFound })
                else { continue }
                result[text.substring(with: match.range(at: 1)).lowercased()] = text.substring(with: value)
            }
            return result
        }
    }

    private static func clean(_ text: String) -> String {
        var result = text
        for (entity, value) in [
            ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"),
            ("&ndash;", "–"), ("&mdash;", "—"), ("&middot;", "·"), ("&nbsp;", " "), ("&amp;", "&"),
        ] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
