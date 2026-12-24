import SwiftUI

struct MemoryDashboardView: View {
    let model: MemoryViewModel
    @Binding var searchText: String

    var body: some View {
        VStack(spacing: 12) {
            ProcessTableCard(
                mode: .memory,
                groups: model.processGroups,
                processes: model.processes,
                processCount: model.processes.count,
                physicalBytes: model.latest?.physicalBytes ?? 0,
                errorMessage: model.processError,
                filter: $searchText,
                onRefresh: { model.refreshProcessesNow() }
            )
            .frame(maxHeight: .infinity)

            MemoryStatusBar(
                snapshot: model.latest,
                samples: model.history.samples
            )
            .frame(height: 112)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
