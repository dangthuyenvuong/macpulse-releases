import Foundation

/// One list item of `tinh-nang.md`.
public struct PlanFeature: Identifiable, Hashable, Sendable {
    /// The heading it is under.
    public let section: String
    public let text: String
    /// The indented lines below it.
    public let details: [String]
    public let isTicked: Bool
    /// Tells apart two items with the same words in one section.
    let occurrence: Int

    public var id: String { "\(section)\u{1}\(occurrence)\u{1}\(text)" }
}

public struct PlanFeatureSection: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case doing, wanted, done, other }

    public let title: String
    public let kind: Kind
    public let features: [PlanFeature]

    public var id: String { title }
}

/// The features are read from and written to the Markdown itself: every change
/// is made to a fresh read and touches only the lines of one item, so what else
/// the user or an AI wrote stays.
extension PlanDocuments {
    private static let doing = "Đang làm"

    /// What the file says changed under the change asked for.
    public struct FeatureMoved: LocalizedError {
        public var errorDescription: String? { "Danh sách vừa được sửa ở nơi khác, hãy thử lại." }
    }

    private struct Item {
        let feature: PlanFeature
        let lines: Range<Int>
    }

    private struct Parsed {
        var lines: [String]
        let newline: String
        /// Each `## ` heading with the lines under it.
        var sections: [(title: String, body: Range<Int>)] = []
        var items: [Item] = []
    }

    /// "Đang làm", "Muốn thêm" and "Đã có", then any other section of the file.
    public func featureSections() -> [PlanFeatureSection] {
        let parsed = (try? parse()) ?? Parsed(lines: [], newline: "\n")
        let standard: [(String, PlanFeatureSection.Kind)] =
            [(Self.doing, .doing), (Self.wanted, .wanted), (Self.done, .done)]
        var titles = standard
        for section in parsed.sections where !titles.contains(where: { Self.same($0.0, section.title) }) {
            titles.append((section.title, .other))
        }
        return titles.map { title, kind in
            PlanFeatureSection(
                title: title, kind: kind,
                features: parsed.items.map(\.feature).filter { Self.same($0.section, title) }
            )
        }
    }

    /// The features not finished yet: those of any section but "Đã có", without
    /// the ticked ones.
    public func openFeatures() -> [String] {
        var found: [String] = []
        for item in (try? parse())?.items ?? [] where !Self.same(item.feature.section, Self.done) && !item.feature.isTicked {
            let text = String(item.feature.text.prefix(300))
            if !found.contains(text) { found.append(text) }
            if found.count == Self.featureLimit { break }
        }
        return found
    }

    /// Writes a feature at the end of a section, "Muốn thêm" unless said, and
    /// gives it back as it is listed; nil when there is nothing to write.
    @discardableResult
    public func addFeature(_ name: String, to section: String? = nil) throws -> String? {
        let words = Self.words(name)
        guard !words.isEmpty else { return nil }
        let feature = String(words.prefix(300))
        let target = section ?? Self.wanted
        if openFeatures().contains(feature), section == nil { return feature }
        try create(featuresDocument)
        var parsed = try parse()
        Self.append(["- " + words], to: target, in: &parsed)
        try write(parsed)
        return feature
    }

    public func editFeature(_ feature: PlanFeature, to name: String) throws {
        let words = Self.words(name)
        guard !words.isEmpty, words != feature.text else { return }
        var parsed = try parse()
        let index = try line(of: feature, in: parsed)
        let old = parsed.lines[index]
        // The bullet and the tick stay as they were written.
        var prefix = String(old.prefix(2))
        let rest = old.dropFirst(2).drop { $0 == " " }
        if Self.isBox(rest) { prefix += rest.prefix(3) + " " }
        parsed.lines[index] = prefix + words
        try write(parsed)
    }

    public func moveFeature(_ feature: PlanFeature, to section: String) throws {
        guard !Self.same(feature.section, section) else { return }
        var parsed = try parse()
        var block = try take(feature, from: &parsed)
        // The section says how far it is; a tick would contradict it.
        let rest = block[0].dropFirst(2).drop { $0 == " " }
        if Self.isBox(rest) { block[0] = "- " + rest.dropFirst(3).drop { $0 == " " } }
        parsed = Self.parsed(parsed.lines, newline: parsed.newline)
        Self.append(block, to: section, in: &parsed)
        try write(parsed)
    }

    public func removeFeature(_ feature: PlanFeature) throws {
        var parsed = try parse()
        _ = try take(feature, from: &parsed)
        try write(parsed)
    }

    // MARK: - Lines

    private func line(of feature: PlanFeature, in parsed: Parsed) throws -> Int {
        guard let item = parsed.items.first(where: { $0.feature.id == feature.id }) else { throw FeatureMoved() }
        return item.lines.lowerBound
    }

    private func take(_ feature: PlanFeature, from parsed: inout Parsed) throws -> [String] {
        guard let item = parsed.items.first(where: { $0.feature.id == feature.id }) else { throw FeatureMoved() }
        let block = Array(parsed.lines[item.lines])
        parsed.lines.removeSubrange(item.lines)
        // An emptied list must not leave two blank lines.
        let at = item.lines.lowerBound
        if at > 0, at < parsed.lines.count, Self.isBlank(parsed.lines[at - 1]), Self.isBlank(parsed.lines[at]) {
            parsed.lines.remove(at: at)
        }
        return block
    }

    private static func append(_ block: [String], to title: String, in parsed: inout Parsed) {
        if let body = parsed.sections.first(where: { same($0.title, title) })?.body {
            if let last = parsed.lines[body].lastIndex(where: { !isBlank($0) }) {
                parsed.lines.insert(contentsOf: block, at: last + 1)
            } else {
                // An empty section: one blank line on each side of the list.
                parsed.lines.replaceSubrange(body, with: [""] + block + [""])
            }
        } else {
            while parsed.lines.last.map(isBlank) == true { parsed.lines.removeLast() }
            parsed.lines += ["", "## " + title, ""] + block + [""]
        }
    }

    private func write(_ parsed: Parsed) throws {
        try Data(parsed.lines.joined(separator: parsed.newline).utf8)
            .write(to: featuresDocument.url, options: .atomic)
    }

    /// Nothing when there is no file yet.
    private func parse() throws -> Parsed {
        let url = featuresDocument.url
        guard FileManager.default.fileExists(atPath: url.path) else { return Parsed(lines: [], newline: "\n") }
        let text = try read(url)
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        return Self.parsed(text.components(separatedBy: newline), newline: newline)
    }

    private static func parsed(_ lines: [String], newline: String) -> Parsed {
        var parsed = Parsed(lines: lines, newline: newline)
        var section: (title: String, start: Int)?
        var seen: [String: Int] = [:]
        var fenced = false
        var index = 0
        func close(at end: Int) {
            if let section { parsed.sections.append((section.title, section.start..<end)) }
            section = nil
        }
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fenced.toggle()
            } else if !fenced, line.hasPrefix("# ") {
                close(at: index)
            } else if !fenced, line.hasPrefix("## ") {
                close(at: index)
                let title = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    .precomposedStringWithCanonicalMapping
                section = (title, index + 1)
            } else if !fenced, let section, line.hasPrefix("- ") || line.hasPrefix("* ") {
                var text = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                var ticked = false
                if isBox(Substring(text)) {
                    ticked = text.prefix(3).lowercased() == "[x]"
                    text = text.dropFirst(3).trimmingCharacters(in: .whitespaces)
                }
                var end = index + 1
                var next = end
                while next < lines.count, isBlank(lines[next]) || lines[next].first == " " || lines[next].first == "\t" {
                    if !isBlank(lines[next]) { end = next + 1 }
                    next += 1
                }
                if !text.isEmpty {
                    let key = section.title.lowercased() + "\u{1}" + text
                    seen[key, default: 0] += 1
                    let details = lines[(index + 1)..<end].map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    parsed.items.append(Item(
                        feature: PlanFeature(
                            section: section.title, text: text, details: details,
                            isTicked: ticked, occurrence: seen[key] ?? 1
                        ),
                        lines: index..<end
                    ))
                }
                index = end
                continue
            }
            index += 1
        }
        close(at: lines.count)
        return parsed
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.precomposedStringWithCanonicalMapping.lowercased() == b.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

    private static func isBox(_ text: Substring) -> Bool {
        ["[ ]", "[x]"].contains(text.prefix(3).lowercased())
    }

    private static func words(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
