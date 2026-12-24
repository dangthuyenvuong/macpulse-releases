import SwiftUI

/// The icon of a file in the tree, picked from its name.
struct FileIcon: View {
    private enum Glyph {
        case symbol(String)
        case badge(String)
    }

    let name: String

    var body: some View {
        let (glyph, color) = Self.style(of: name.lowercased())
        Group {
            switch glyph {
            case .symbol(let symbol):
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
            case .badge(let text):
                Text(text)
                    .font(.system(size: 9.5, weight: .bold))
            }
        }
        .foregroundStyle(color)
        .frame(width: 16)
        .accessibilityHidden(true)
    }

    private static func style(of name: String) -> (Glyph, Color) {
        let blue = Color(red: 0.32, green: 0.6, blue: 0.73)
        let yellow = Color(red: 0.8, green: 0.78, blue: 0.3)
        let orange = Color(red: 0.89, green: 0.47, blue: 0.2)
        let purple = Color(red: 0.63, green: 0.45, blue: 0.77)
        let green = Color(red: 0.55, green: 0.76, blue: 0.29)
        let red = Color(red: 0.8, green: 0.25, blue: 0.27)
        let gray = Color(white: 0.62)

        // Whole names first; they say more than the extension does.
        if name.hasPrefix("readme") { return (.symbol("info.circle"), blue) }
        if name.hasPrefix(".env") { return (.symbol("key"), yellow) }
        if name.hasPrefix(".git") { return (.symbol("arrow.triangle.branch"), orange) }
        if name == "makefile" { return (.symbol("hammer"), orange) }
        if name.hasPrefix("dockerfile") || name.hasPrefix("docker-compose") {
            return (.symbol("shippingbox"), blue)
        }
        if name.hasSuffix("-lock.json") || name.hasSuffix(".lock") || name.hasSuffix(".resolved")
            || name == "pnpm-lock.yaml" {
            return (.symbol("lock"), gray)
        }

        switch (name as NSString).pathExtension {
        case "ts", "tsx": return (.badge("TS"), blue)
        case "js", "jsx", "mjs", "cjs": return (.badge("JS"), yellow)
        case "swift": return (.symbol("swift"), orange)
        case "py": return (.badge("PY"), blue)
        case "go": return (.badge("GO"), blue)
        case "rs": return (.badge("RS"), orange)
        case "java": return (.badge("J"), red)
        case "kt", "kts": return (.badge("K"), purple)
        case "dart": return (.badge("D"), blue)
        case "rb": return (.symbol("diamond.fill"), red)
        case "c", "h", "cpp", "hpp", "m": return (.badge("C"), blue)
        case "json", "jsonc": return (.badge("{ }"), yellow)
        case "html", "xml", "vue", "svelte", "plist":
            return (.symbol("chevron.left.forwardslash.chevron.right"), orange)
        case "css", "scss", "less": return (.badge("#"), purple)
        case "md", "mdx": return (.symbol("arrow.down"), blue)
        case "yml", "yaml", "toml", "ini", "conf": return (.symbol("gearshape"), purple)
        case "sh", "zsh", "bash": return (.symbol("terminal"), green)
        case "sql", "db", "sqlite": return (.symbol("cylinder"), purple)
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "icns", "ico", "heic":
            return (.symbol("photo"), green)
        case "mp4", "mov", "webm": return (.symbol("film"), purple)
        case "mp3", "wav", "m4a": return (.symbol("waveform"), purple)
        case "zip", "tar", "gz", "rar", "7z", "dmg": return (.symbol("archivebox"), yellow)
        case "pdf": return (.symbol("doc.richtext"), red)
        default: return (.symbol("doc.text"), gray)
        }
    }
}
