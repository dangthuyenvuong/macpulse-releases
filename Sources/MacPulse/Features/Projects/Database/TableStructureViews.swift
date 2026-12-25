import MacPulseCore
import MacPulseDatabase
import SwiftUI

/// Columns, keys and indexes of a table.
struct TablePropertiesView: View {
    let structure: TableStructure

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                heading("Cột (\(structure.columns.count))")
                line("Tên", "Kiểu", "Null", "Mặc định", isHeader: true)
                ForEach(structure.columns, id: \.name) { column in
                    line(
                        (column.isPrimaryKey ? "🔑 " : "") + column.name, column.type,
                        column.isNullable ? "Có" : "Không", column.defaultValue
                    )
                }
                if !structure.foreignKeys.isEmpty {
                    heading("Khóa ngoại")
                    ForEach(Array(structure.foreignKeys.enumerated()), id: \.offset) { _, key in
                        text("\(key.name): \(key.schema).\(key.table) (\(key.columns.joined(separator: ", "))) → "
                            + "\(key.referencedSchema).\(key.referencedTable) "
                            + "(\(key.referencedColumns.joined(separator: ", ")))")
                    }
                }
                if !structure.indexes.isEmpty {
                    heading("Index")
                    ForEach(structure.indexes, id: \.name) { text($0.definition) }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .bold)).padding(.top, 10).padding(.bottom, 6)
    }

    private func text(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 11.5, design: .monospaced))
            .textSelection(.enabled)
            .padding(.vertical, 3)
    }

    private func line(
        _ name: String, _ type: String, _ nullable: String, _ value: String, isHeader: Bool = false
    ) -> some View {
        HStack(spacing: 10) {
            Text(name).frame(width: 200, alignment: .leading)
            Text(type).frame(width: 220, alignment: .leading)
            Text(nullable).frame(width: 50, alignment: .leading)
            Text(value).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12))
        .foregroundStyle(isHeader ? Theme.secondaryText : Color.white)
        .lineLimit(1)
        .textSelection(.enabled)
        .frame(height: 24)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 1) }
    }
}

/// The table between the tables pointing at it and the ones it points at.
/// Tables can be dragged where the user wants them; a column shows its details.
struct TableDiagramView: View {
    let model: DatabaseModel
    let ref: TableRef
    let structure: TableStructure

    private struct Box {
        var name: [String]
        var columns: [MacPulseDatabase.TableColumn]
        var origin: CGPoint = .zero
        var height: CGFloat { 26 + CGFloat(min(columns.count, 30)) * 18 + (columns.count > 30 ? 18 : 0) + 6 }
        var id: String { name.joined(separator: ".") }
    }

    private struct ColumnID: Equatable {
        var box: String
        var column: String
    }

    private static let width: CGFloat = 230
    private static let gap: CGFloat = 90

    /// The table being dragged and how far.
    @State private var drag: (box: String, by: CGSize)?
    @State private var selected: ColumnID?

    var body: some View {
        let (boxes, links, size) = layout()
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for link in links {
                        let (from, to) = (link.from, link.to)
                        // Curve out of the side each end is on.
                        let out: CGFloat = link.fromRight ? Self.gap / 2 : -Self.gap / 2
                        let into: CGFloat = link.toRight ? Self.gap / 2 : -Self.gap / 2
                        var path = Path()
                        path.move(to: from)
                        path.addCurve(
                            to: to,
                            control1: CGPoint(x: from.x + out, y: from.y),
                            control2: CGPoint(x: to.x + into, y: to.y)
                        )
                        context.stroke(path, with: .color(Theme.selection), lineWidth: 1.5)
                        // The dot is on the referenced end.
                        let dot = CGRect(x: to.x - 4, y: to.y - 4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: dot), with: .color(Theme.selection))
                    }
                }
                ForEach(boxes, id: \.id) { box in
                    view(box)
                        .gesture(dragging(box))
                        // Padding, not offset, so a popover opens beside its column.
                        .padding(.leading, box.origin.x)
                        .padding(.top, box.origin.y)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .coordinateSpace(name: "diagram")
        }
        .contextMenu {
            Button("Sắp xếp lại") { model.diagrams[ref.path] = nil }
        }
        .overlay(alignment: .bottomLeading) {
            if structure.foreignKeys.isEmpty {
                Text("Bảng này không có khóa ngoại.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(10)
            }
        }
    }

    private func dragging(_ box: Box) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("diagram"))
            .onChanged { drag = (box.id, $0.translation) }
            .onEnded { _ in
                // The box is already drawn where it was dropped.
                model.diagrams[ref.path, default: [:]][box.id] = box.origin
                drag = nil
            }
    }

    private func view(_ box: Box) -> some View {
        let isCenter = box.name == [ref.schema, ref.table]
        return VStack(alignment: .leading, spacing: 0) {
            Text(box.name[0] == ref.schema ? box.name[1] : box.id)
                .font(.system(size: 12, weight: .bold))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(width: Self.width, height: 26, alignment: .leading)
                .background(isCenter ? Theme.selection.opacity(0.45) : Theme.cardBackgroundStrong)
                .contentShape(Rectangle())
            ForEach(box.columns.prefix(30), id: \.name) { column in
                row(column, of: box)
            }
            if box.columns.count > 30 {
                Text("… và \(box.columns.count - 30) cột nữa")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 8)
                    .frame(height: 18)
            }
        }
        .frame(width: Self.width, height: box.height, alignment: .top)
        .background(Theme.sidebarBackground)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.cardBorder))
    }

    private func row(_ column: MacPulseDatabase.TableColumn, of box: Box) -> some View {
        let id = ColumnID(box: box.id, column: column.name)
        return HStack {
            Text((column.isPrimaryKey ? "🔑 " : "") + column.name)
            Spacer(minLength: 6)
            Text(column.type).foregroundStyle(Theme.tertiaryText)
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 18)
        .background(selected == id ? Theme.selection.opacity(0.55) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { selected = id }
        .popover(
            isPresented: Binding(
                get: { selected == id },
                set: { if !$0, selected == id { selected = nil } }
            ),
            arrowEdge: .trailing
        ) {
            details(column, of: box)
        }
    }

    private func details(_ column: MacPulseDatabase.TableColumn, of box: Box) -> some View {
        var lines = [
            ("Bảng", box.id), ("Kiểu", column.type), ("Cho phép NULL", column.isNullable ? "Có" : "Không"),
            ("Khóa chính", column.isPrimaryKey ? "Có" : "Không"),
        ]
        if !column.defaultValue.isEmpty { lines.append(("Mặc định", column.defaultValue)) }
        for key in structure.foreignKeys {
            if [key.schema, key.table] == box.name, let index = key.columns.firstIndex(of: column.name),
               index < key.referencedColumns.count {
                lines.append(("Tham chiếu tới", "\(key.referencedTable).\(key.referencedColumns[index])"))
            }
            if [key.referencedSchema, key.referencedTable] == box.name,
               let index = key.referencedColumns.firstIndex(of: column.name), index < key.columns.count {
                lines.append(("Được tham chiếu bởi", "\(key.table).\(key.columns[index])"))
            }
        }
        // Indexes are read for the table itself only.
        if box.name == [ref.schema, ref.table] {
            for index in structure.indexes where Self.covers(index.definition, column.name) {
                lines.append(("Index", index.name))
            }
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(column.name).font(.system(size: 13, weight: .bold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(line.0).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
                    Text(line.1).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 12))
        .textSelection(.enabled)
        .padding(12)
        .frame(width: 320, alignment: .leading)
    }

    /// Whether the column is named between the parentheses of an index.
    private static func covers(_ definition: String, _ column: String) -> Bool {
        guard let open = definition.firstIndex(of: "(") else { return false }
        return definition[open...]
            .split { "(), ".contains($0) }
            .contains { $0 == column || $0 == "\"\(column)\"" }
    }

    private struct Link {
        var from: CGPoint
        var fromRight: Bool
        var to: CGPoint
        var toRight: Bool
    }

    /// Left: tables with a key to this one. Right: tables this one has a key to.
    /// A table the user dragged stays where it was left.
    private func layout() -> (boxes: [Box], links: [Link], size: CGSize) {
        let center = [ref.schema, ref.table]
        let incoming = Set(structure.foreignKeys
            .filter { [$0.referencedSchema, $0.referencedTable] == center }
            .map { [$0.schema, $0.table] })
        var left: [Box] = [], right: [Box] = []
        for neighbor in structure.neighbors {
            let box = Box(name: [neighbor.schema, neighbor.table], columns: neighbor.columns)
            if incoming.contains(box.name) { left.append(box) } else { right.append(box) }
        }

        func stack(_ boxes: inout [Box], x: CGFloat) {
            var y: CGFloat = 20
            for index in boxes.indices {
                boxes[index].origin = CGPoint(x: x, y: y)
                y += boxes[index].height + 24
            }
        }
        let middle = left.isEmpty ? 20 : 20 + Self.width + Self.gap
        var own = [Box(name: center, columns: structure.columns)]
        stack(&left, x: 20)
        stack(&own, x: middle)
        stack(&right, x: middle + Self.width + Self.gap)
        var boxes = left + own + right

        let saved = model.diagrams[ref.path] ?? [:]
        for index in boxes.indices {
            var origin = saved[boxes[index].id] ?? boxes[index].origin
            if let drag, drag.box == boxes[index].id {
                origin = CGPoint(x: max(0, origin.x + drag.by.width), y: max(0, origin.y + drag.by.height))
            }
            boxes[index].origin = origin
        }

        var links: [Link] = []
        for key in structure.foreignKeys {
            guard let from = boxes.first(where: { $0.name == [key.schema, key.table] }),
                  let to = boxes.first(where: { $0.name == [key.referencedSchema, key.referencedTable] })
            else { continue }
            // Each end leaves from the side facing the other table.
            let fromRight = from.origin.x <= to.origin.x
            let toRight = to.origin.x < from.origin.x || from.id == to.id
            links.append(Link(
                from: anchor(from, column: key.columns.first, right: fromRight), fromRight: fromRight,
                to: anchor(to, column: key.referencedColumns.first, right: toRight), toRight: toRight
            ))
        }
        let size = CGSize(
            width: (boxes.map { $0.origin.x + Self.width }.max() ?? 0) + 20,
            height: (boxes.map { $0.origin.y + $0.height }.max() ?? 0) + 24
        )
        return (boxes, links, size)
    }

    private func anchor(_ box: Box, column: String?, right: Bool) -> CGPoint {
        let row = box.columns.prefix(30).firstIndex { $0.name == column }
        return CGPoint(
            x: box.origin.x + (right ? Self.width : 0),
            y: box.origin.y + (row.map { 26 + CGFloat($0) * 18 + 9 } ?? 13)
        )
    }
}
