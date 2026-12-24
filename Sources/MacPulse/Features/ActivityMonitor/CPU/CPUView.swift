import SwiftUI

struct CPUView: View {
    let model: CPUViewModel
    @Binding var searchText: String

    var body: some View {
        VStack(spacing: 12) {
            ProcessTableCard(
                mode: .cpu,
                groups: model.processGroups,
                processes: model.processes,
                processCount: model.processes.count,
                physicalBytes: 0,
                errorMessage: model.processError,
                filter: $searchText,
                onRefresh: { model.refreshProcessesNow() }
            )
            .frame(maxHeight: .infinity)

            CPUStatusBar(
                snapshot: model.latest,
                samples: model.history.samples,
                processCount: model.processes.count
            )
            .frame(height: 112)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
