import SwiftUI

/// Says that a toolbar button's command has ended, on whatever screen is shown.
struct ButtonRunBanner: View {
    let model: ProjectsViewModel
    let show: () -> Void

    var body: some View {
        if let result = model.buttonRuns.news.first {
            let succeeded = result.outcome == .succeeded
            HStack(spacing: 12) {
                Image(systemName: succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(succeeded ? Theme.green : Theme.red)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(result.run.title) \(succeeded ? "đã xong" : "bị lỗi")")
                        .font(.system(size: 13, weight: .semibold))
                    Text(detail(result))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                }

                Button("Đóng") { model.buttonRuns.dismiss(result) }
                if !result.closesTerminal {
                    Button("Xem terminal") {
                        model.buttonRuns.dismiss(result)
                        model.showButtonTerminal(result.run)
                        show()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.selection)
                }
            }
            .padding(14)
            .background(Theme.sidebarBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.cardBorder))
            .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
            .padding(16)
        }
    }

    private func detail(_ result: ButtonRunsModel.Result) -> String {
        let name = model.projects.first { $0.id == result.run.projectID }?.name ?? ""
        if case .failed(let status) = result.outcome { return "\(name) · mã thoát \(status)" }
        return name
    }
}
