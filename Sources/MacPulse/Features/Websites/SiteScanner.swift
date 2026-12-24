import AppKit
import MacPulseCore

/// Fetches a page's name and icon, without keeping cookies from the visit.
enum SiteScanner {
    struct Result: Sendable {
        var url: URL
        var name: String
        var icon: Data?
    }

    static func scan(_ url: URL) async throws -> Result {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await fetch(url, session: session, limit: 1_000_000)
        let html = String(decoding: data, as: UTF8.self)
        let final = response.url ?? url

        var icon: Data?
        for candidate in WebsiteMetadata.iconURLs(html: html, url: final).prefix(4) {
            try Task.checkCancellation()
            guard let (data, response) = try? await fetch(candidate, session: session, limit: 2_000_000),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let png = png(from: data)
            else { continue }
            icon = png
            break
        }
        return Result(url: url, name: WebsiteMetadata.name(html: html, url: final), icon: icon)
    }

    private static func fetch(_ url: URL, session: URLSession, limit: Int) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit { break }
        }
        return (data, response)
    }

    /// Redraws any supported image as a small square PNG.
    private static func png(from data: Data) -> Data? {
        guard let image = NSImage(data: data), image.isValid,
              let bitmap = NSBitmapImageRep(
                  bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
              ),
              let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
