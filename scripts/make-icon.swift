// Draws the app icon and writes an .iconset folder.
// Usage: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

/// Everything is drawn on a 1024 pt canvas and scaled to `size` pixels.
func render(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let scale = CGFloat(size) / 1024
    c.scaleBy(x: scale, y: scale)

    // Plate on the macOS icon grid: 824 pt square, 100 pt margin.
    let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                       cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale, color: rgb(0, 0, 0, 0.35))
    c.addPath(plate)
    c.setFillColor(rgb(0.07, 0.08, 0.11))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(plate)
    c.clip()
    c.drawLinearGradient(gradient([rgb(0.13, 0.17, 0.27), rgb(0.045, 0.05, 0.075)]),
                         start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.drawRadialGradient(gradient([rgb(0.12, 0.54, 1, 0.30), rgb(0.12, 0.54, 1, 0)]),
                         startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                         endCenter: CGPoint(x: 512, y: 512), endRadius: 430, options: [])

    // Chart grid, left out at small sizes where it only adds noise.
    if size >= 128 {
        c.setStrokeColor(rgb(1, 1, 1, 0.055))
        c.setLineWidth(3)
        for v in stride(from: CGFloat(100 + 824 / 6), to: 920, by: 824 / 6) {
            c.move(to: CGPoint(x: v, y: 100)); c.addLine(to: CGPoint(x: v, y: 924))
            c.move(to: CGPoint(x: 100, y: v)); c.addLine(to: CGPoint(x: 924, y: v))
        }
        c.strokePath()
    }

    // Pulse line, thicker at small sizes so it stays readable.
    let points: [(CGFloat, CGFloat)] = [(176, 500), (330, 500), (388, 610), (470, 290),
                                        (568, 752), (646, 420), (694, 500), (848, 500)]
    let line = CGMutablePath()
    line.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
    let width: CGFloat = size <= 32 ? 78 : size <= 64 ? 62 : 46

    c.saveGState()
    c.setShadow(offset: .zero, blur: 48 * scale, color: rgb(0.15, 0.65, 1, 0.9))
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.addPath(line)
    c.setLineWidth(width)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.replacePathWithStrokedPath()
    c.clip()
    // Theme.iconBlue to Theme.chartCached.
    c.drawLinearGradient(gradient([rgb(0.12, 0.54, 1), rgb(0.30, 0.75, 1), rgb(0.36, 0.84, 0.64)]),
                         start: CGPoint(x: 176, y: 512), end: CGPoint(x: 848, y: 512),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.endTransparencyLayer()
    c.restoreGState()
    c.restoreGState()

    return rep.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = "icon_\(points)x\(points)\(factor == 2 ? "@2x" : "").png"
        try render(points * factor).write(to: out.appendingPathComponent(name))
    }
}
