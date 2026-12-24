import SwiftUI

/// VS Code's icon and color names for a task, as the nearest system equivalents.
enum TaskIcon {
    private static let symbols: [String: String] = [
        "watch": "clock", "clock": "clock", "history": "clock.arrow.circlepath",
        "tools": "wrench.and.screwdriver", "wrench": "wrench",
        "server": "server.rack", "server-process": "server.rack", "server-environment": "server.rack",
        "globe": "globe", "browser": "globe", "plug": "powerplug", "database": "cylinder.split.1x2",
        "debug": "ladybug", "bug": "ladybug", "play": "play", "rocket": "paperplane",
        "package": "shippingbox", "beaker": "testtube.2", "gear": "gearshape", "settings-gear": "gearshape",
        "sync": "arrow.triangle.2.circlepath", "refresh": "arrow.clockwise", "cloud": "cloud",
        "flame": "flame", "zap": "bolt", "symbol-event": "bolt", "mail": "envelope",
        "search": "magnifyingglass", "code": "chevron.left.forwardslash.chevron.right",
        "device-mobile": "iphone", "eye": "eye", "check": "checkmark", "book": "book",
    ]

    private static let colors: [String: Color] = [
        "black": .gray, "red": Theme.red, "green": Theme.green, "yellow": Theme.yellow,
        "blue": Theme.iconBlue, "magenta": .purple, "cyan": .cyan, "white": .white,
    ]

    static func symbol(_ name: String?) -> String {
        name.flatMap { symbols[$0] } ?? "terminal"
    }

    /// Takes names such as `terminal.ansiBrightRed`.
    static func color(_ name: String?) -> Color {
        guard let name, name.hasPrefix("terminal.ansi") else { return Theme.secondaryText }
        let hue = name.dropFirst("terminal.ansi".count).replacingOccurrences(of: "Bright", with: "")
        return colors[hue.lowercased()] ?? Theme.secondaryText
    }
}
