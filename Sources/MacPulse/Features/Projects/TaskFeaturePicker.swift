import MacPulseCore
import SwiftUI

/// Picks the unfinished features of the plan a task works on, or writes a new one.
struct FeatureRow<Row: View>: View {
    let model: ProjectsViewModel
    let projectID: UUID
    @Binding var features: [String]?
    /// Lays the control out as the other properties of the task are.
    @ViewBuilder let row: (AnyView) -> Row

    @State private var choosing = false

    private var chosen: [String] { features ?? [] }

    var body: some View {
        row(AnyView(button))
    }

    private var button: some View {
        Button {
            choosing = true
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                if chosen.isEmpty {
                    Text("Chọn tính năng…").foregroundStyle(Theme.secondaryText)
                } else {
                    ForEach(chosen, id: \.self) { Text($0).lineLimit(2) }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
            FeatureChoices(model: model, projectID: projectID, features: $features)
        }
    }
}

/// The content of the popover. It reads the plan itself: state of the row that
/// only the popover read would still hold its old value when first shown.
private struct FeatureChoices: View {
    let model: ProjectsViewModel
    let projectID: UUID
    @Binding var features: [String]?

    @State private var open: [String] = []
    @State private var name = ""
    @State private var failure: String?

    private var chosen: [String] { features ?? [] }

    var body: some View {
        // One no longer open (finished or reworded) stays listed, to take it off.
        let items = chosen.filter { !open.contains($0) } + open
        return VStack(alignment: .leading, spacing: 6) {
            if items.isEmpty {
                Text("Chưa có tính năng nào chưa xong.")
                    .foregroundStyle(Theme.secondaryText)
                    .padding(6)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(items, id: \.self) { item in
                            WorkMenuRow(title: item, icon: chosen.contains(item) ? "checkmark.square.fill" : "square") {
                                toggle(item)
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(items.count) * 30, 280))
            }
            Divider()
            TextField("Tính năng mới, Enter để thêm", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            if let failure {
                Text(failure).font(.caption).foregroundStyle(Theme.yellow)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 13))
        .padding(8)
        .frame(width: 380)
        .onAppear { open = model.openFeatures(of: projectID) ?? [] }
    }

    private func toggle(_ item: String) {
        var next = chosen
        if let index = next.firstIndex(of: item) {
            next.remove(at: index)
        } else {
            next.append(item)
        }
        features = next.isEmpty ? nil : next
    }

    private func add() {
        do {
            guard let added = try model.addFeature(name, to: projectID) else { return }
            open = model.openFeatures(of: projectID) ?? []
            if !chosen.contains(added) { toggle(added) }
            name = ""
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
