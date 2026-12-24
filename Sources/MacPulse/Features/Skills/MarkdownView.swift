import MacPulseCore
import SwiftUI

struct MarkdownView: View {
    let blocks: [MarkdownBlock]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inline(text)
                .font(headingFont(level))
                .foregroundStyle(.white)
                .padding(.top, level <= 2 ? 8 : 2)

        case .paragraph(let text):
            inline(text)
                .font(.system(size: 13.5))
                .foregroundStyle(bodyColor)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)

        case .listItem(let indent, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                markerView(marker)
                inline(text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(bodyColor)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) / 2 * 10)

        case .code(let language, let text):
            codeBlock(language: language, code: text)

        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Theme.selection.opacity(0.65))
                    .frame(width: 3)

                inline(text)
                    .font(.system(size: 13))
                    .italic()
                    .foregroundStyle(Theme.secondaryText)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .divider:
            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)
                .padding(.vertical, 3)

        case .table(let headers, let rows):
            table(headers: headers, rows: rows)
        }
    }

    private var bodyColor: Color { Color.white.opacity(0.82) }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .system(size: 24, weight: .semibold)
        case 2: .system(size: 20, weight: .semibold)
        case 3: .system(size: 17, weight: .semibold)
        case 4: .system(size: 15, weight: .semibold)
        default: .system(size: 13.5, weight: .semibold)
        }
    }

    private func markerView(_ marker: MarkdownListMarker) -> some View {
        Group {
            switch marker {
            case .bullet:
                Text("•")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.secondaryText)
            case .ordered(let number):
                Text("\(number).")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
            case .task(let checked):
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 11))
                    .foregroundStyle(checked ? Theme.green : Theme.secondaryText)
            }
        }
        .frame(minWidth: 16, alignment: .trailing)
    }

    private func codeBlock(language: String?, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let language {
                Text(language.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(0.24))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        }
    }

    private func table(headers: [String], rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 7) {
                GridRow {
                    ForEach(headers.indices, id: \.self) { column in
                        inline(headers[column])
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }

                ForEach(rows.indices, id: \.self) { rowIndex in
                    GridRow {
                        ForEach(headers.indices, id: \.self) { column in
                            let value = rows[rowIndex].indices.contains(column)
                                ? rows[rowIndex][column]
                                : ""
                            inline(value)
                                .font(.system(size: 12))
                                .foregroundStyle(bodyColor)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.cardBackground)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        }
    }

    private func inline(_ string: String) -> Text {
        guard var attributed = try? AttributedString(
            markdown: string,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return Text(string)
        }

        var decorations: [(range: Range<AttributedString.Index>, isCode: Bool, isLink: Bool)] = []
        for run in attributed.runs {
            let isCode = run.inlinePresentationIntent?.contains(.code) ?? false
            let isLink = run.link != nil
            if isCode || isLink {
                decorations.append((run.range, isCode, isLink))
            }
        }

        for decoration in decorations {
            if decoration.isCode {
                attributed[decoration.range].font = .system(size: 12.5, design: .monospaced)
                attributed[decoration.range].foregroundColor = Color(red: 0.95, green: 0.64, blue: 0.78)
                attributed[decoration.range].backgroundColor = Color.white.opacity(0.08)
            }
            if decoration.isLink {
                attributed[decoration.range].foregroundColor = Theme.iconBlue
            }
        }

        return Text(attributed)
    }
}
