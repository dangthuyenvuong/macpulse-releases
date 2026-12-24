import Foundation
import MacPulseCore
import SwiftUI

enum ProcessTableMode {
    case memory
    case cpu
}

struct ProcessTableCard: View {
    let mode: ProcessTableMode
    let groups: [ProcessGroup]
    let processes: [ProcessMemory]
    let processCount: Int
    let physicalBytes: UInt64
    let errorMessage: String?
    let onRefresh: () -> Void

    @Binding var filter: String
    @State private var sortColumn: SortColumn
    @State private var sortAscending: Bool
    @State private var expandedGroups: Set<String>
    @State private var activeAlert: TableAlert?

    private enum SortColumn: String {
        case name
        case memory
        case percent
        case threads
        case pid
        case user
        case realMemory
    }

    private let memoryWidth: CGFloat = 78
    private let percentWidth: CGFloat = 62
    private let threadsWidth: CGFloat = 56
    private let pidWidth: CGFloat = 54
    private let userWidth: CGFloat = 116
    private let realMemoryWidth: CGFloat = 82

    init(
        mode: ProcessTableMode,
        groups: [ProcessGroup],
        processes: [ProcessMemory],
        processCount: Int,
        physicalBytes: UInt64,
        errorMessage: String?,
        filter: Binding<String>,
        onRefresh: @escaping () -> Void
    ) {
        self.mode = mode
        self.groups = groups
        self.processes = processes
        self.processCount = processCount
        self.physicalBytes = physicalBytes
        self.errorMessage = errorMessage
        self._filter = filter
        self.onRefresh = onRefresh
        let activity = AppStateController.shared.state.activity
        let saved = mode == .cpu ? activity?.cpuTable : activity?.memoryTable
        _sortColumn = State(initialValue: saved.flatMap { SortColumn(rawValue: $0.sortColumn) }
            ?? (mode == .cpu ? .percent : .memory))
        _sortAscending = State(initialValue: saved?.sortAscending ?? false)
        _expandedGroups = State(initialValue: saved?.expandedGroups ?? [])
    }

    private var query: String {
        filter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentUser: String {
        NSUserName()
    }

    private var filteredGroups: [ProcessGroup] {
        let matching: [ProcessGroup]
        if query.isEmpty {
            matching = groups
        } else {
            matching = groups.filter { group in
                group.name.localizedCaseInsensitiveContains(query)
                    || group.processes.contains {
                        $0.name.localizedCaseInsensitiveContains(query)
                    }
            }
        }

        return matching.sorted { lhs, rhs in
            sortAscending
                ? groupOrderedBefore(lhs, rhs)
                : groupOrderedBefore(rhs, lhs)
        }
    }

    private var displayRows: [ProcessRow] {
        filteredGroups.flatMap { group in
            var rows = [ProcessRow.group(group)]
            if isExpanded(group) {
                rows.append(
                    contentsOf: sortedProcesses(in: group).map {
                        ProcessRow.process(group, $0)
                    }
                )
            }
            return rows
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            cardHeader

            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)

            if groups.isEmpty {
                emptyState
            } else if filteredGroups.isEmpty {
                noMatchesState
            } else {
                columnHeader

                Rectangle()
                    .fill(Theme.divider)
                    .frame(height: 1)

                rows
            }
        }
        .background(PanelBackground())
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .alert(item: $activeAlert) { alert in
            switch alert {
            case .confirm(let target):
                Alert(
                    title: Text(
                        "\(target.force ? "Force kill" : "Kill") \(target.name)?"
                    ),
                    message: Text(confirmationMessage(for: target)),
                    primaryButton: .destructive(
                        Text(target.force ? "Force Kill" : "Kill")
                    ) {
                        performKill(target)
                    },
                    secondaryButton: .cancel()
                )
            case .error(let message):
                Alert(
                    title: Text("Kill Failed"),
                    message: Text(message),
                    dismissButton: .default(Text("OK"))
                )
            }
        }
        .onChange(of: savedState) { _, value in
            var activity = AppStateController.shared.state.activity ?? AppState.Activity()
            if mode == .cpu {
                activity.cpuTable = value
            } else {
                activity.memoryTable = value
            }
            AppStateController.shared.state.activity = activity
        }
        .onChange(of: groups) { _, newValue in
            #if DEBUG
            if ProcessInfo.processInfo.environment["MACPULSE_EXPAND_FIRST"] != nil,
               expandedGroups.isEmpty,
               let first = newValue.first {
                expandedGroups.insert(first.id)
            }
            #endif
        }
    }

    private var savedState: AppState.Table {
        AppState.Table(
            sortColumn: sortColumn.rawValue,
            sortAscending: sortAscending,
            expandedGroups: expandedGroups
        )
    }

    private var cardHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Processes")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)

                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.tertiaryText)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var subtitle: String {
        if query.isEmpty {
            return "\(processCount) processes · \(groups.count) apps"
        }
        return "\(filteredGroups.count) of \(groups.count) apps"
    }

    private var columnHeader: some View {
        HStack(spacing: 0) {
            sortButton(
                title: "Process Name",
                column: .name,
                width: nil,
                alignment: .leading
            )

            if mode == .memory {
                sortButton(
                    title: "Mem",
                    column: .memory,
                    width: memoryWidth,
                    alignment: .trailing
                )
                sortButton(
                    title: "% RAM",
                    column: .percent,
                    width: percentWidth,
                    alignment: .trailing
                )
            } else {
                sortButton(
                    title: "% CPU",
                    column: .percent,
                    width: percentWidth,
                    alignment: .trailing
                )
                sortButton(
                    title: "Mem",
                    column: .memory,
                    width: memoryWidth,
                    alignment: .trailing
                )
            }

            sortButton(
                title: "Threads",
                column: .threads,
                width: threadsWidth,
                alignment: .trailing
            )
            sortButton(
                title: "PID",
                column: .pid,
                width: pidWidth,
                alignment: .trailing
            )
            sortButton(
                title: "User",
                column: .user,
                width: userWidth,
                alignment: .leading,
                leadingPadding: 12
            )

            if mode == .memory {
                sortButton(
                    title: "Real Mem",
                    column: .realMemory,
                    width: realMemoryWidth,
                    alignment: .trailing
                )
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 32)
        .background(Color.white.opacity(0.028))
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(displayRows.enumerated()), id: \.element.id) { index, row in
                    rowView(row, isAlternate: !index.isMultiple(of: 2))
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func rowView(_ row: ProcessRow, isAlternate: Bool) -> some View {
        switch row {
        case .group(let group):
            groupRow(group, isAlternate: isAlternate)
        case .process(let group, let process):
            processRow(group: group, process: process, isAlternate: isAlternate)
        }
    }

    private func groupRow(_ group: ProcessGroup, isAlternate: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(
                    systemName: isExpanded(group)
                        ? "chevron.down"
                        : "chevron.right"
                )
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 10)
                .opacity(group.isExpandable ? 1 : 0)

                ProcessIcon(
                    appBundlePath: group.appBundlePath,
                    executablePath: group.mainProcess.executablePath,
                    size: 20
                )

                Text(group.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if group.isExpandable {
                    Text("\(group.processCount)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 5)
                        .frame(height: 14)
                        .background {
                            Capsule().fill(Color.white.opacity(0.08))
                        }
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if mode == .memory {
                valueCell(
                    MemoryFormat.bytes(group.totalResidentBytes),
                    width: memoryWidth
                )
                valueCell(groupMemoryPercent(group), width: percentWidth)
            } else {
                valueCell(percentString(group.totalCPUPercent), width: percentWidth)
                valueCell(
                    MemoryFormat.bytes(group.totalResidentBytes),
                    width: memoryWidth
                )
            }

            valueCell(group.totalThreads.map(String.init) ?? "—", width: threadsWidth)
            valueCell(String(group.mainProcess.pid), width: pidWidth)
            userCell(group.user)

            if mode == .memory {
                valueCell(
                    group.totalPhysicalFootprintBytes.map(MemoryFormat.bytes) ?? "—",
                    width: realMemoryWidth
                )
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 30)
        .background(isAlternate ? Color.white.opacity(0.026) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            guard group.isExpandable, query.isEmpty else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                if expandedGroups.contains(group.id) {
                    expandedGroups.remove(group.id)
                } else {
                    expandedGroups.insert(group.id)
                }
            }
        }
        .contextMenu {
            groupContextMenu(group)
        }
    }

    private func processRow(
        group: ProcessGroup,
        process: ProcessMemory,
        isAlternate: Bool
    ) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Color.clear.frame(width: 10)

                ProcessIcon(
                    appBundlePath: group.appBundlePath,
                    executablePath: process.executablePath,
                    size: 16
                )
                .frame(width: 20)

                Text(process.name)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)
            }
            .padding(.leading, 16)
            .frame(maxWidth: .infinity, alignment: .leading)

            if mode == .memory {
                valueCell(
                    MemoryFormat.bytes(process.residentBytes),
                    width: memoryWidth
                )
                valueCell(processMemoryPercent(process), width: percentWidth)
            } else {
                valueCell(percentString(process.cpuPercent), width: percentWidth)
                valueCell(
                    MemoryFormat.bytes(process.residentBytes),
                    width: memoryWidth
                )
            }

            valueCell(process.threadCount.map(String.init) ?? "—", width: threadsWidth)
            valueCell(String(process.pid), width: pidWidth)
            userCell(process.user)

            if mode == .memory {
                valueCell(
                    process.physicalFootprintBytes.map(MemoryFormat.bytes) ?? "—",
                    width: realMemoryWidth
                )
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Color.white.opacity(0.92))
        .padding(.horizontal, 16)
        .frame(height: 28)
        .background(isAlternate ? Color.white.opacity(0.026) : Color.clear)
        .contentShape(Rectangle())
        .contextMenu {
            processContextMenu(group: group, process: process)
        }
    }

    @ViewBuilder
    private func groupContextMenu(_ group: ProcessGroup) -> some View {
        if group.user == currentUser {
            Button(role: .destructive) {
                requestKill(
                    name: group.name,
                    roots: Set(group.processes.map(\.pid)),
                    includeDescendants: true,
                    force: false
                )
            } label: {
                Label("Kill \(group.name)…", systemImage: "xmark.octagon")
            }

            Button(role: .destructive) {
                requestKill(
                    name: group.name,
                    roots: Set(group.processes.map(\.pid)),
                    includeDescendants: true,
                    force: true
                )
            } label: {
                Label("Force Kill \(group.name)…", systemImage: "bolt.octagon")
            }
        } else {
            Text("Administrator access required")
        }
    }

    @ViewBuilder
    private func processContextMenu(
        group: ProcessGroup,
        process: ProcessMemory
    ) -> some View {
        if process.user == currentUser {
            Button(role: .destructive) {
                requestKill(
                    name: process.name,
                    roots: [process.pid],
                    includeDescendants: false,
                    force: false
                )
            } label: {
                Label("Kill Process…", systemImage: "xmark.octagon")
            }

            Button(role: .destructive) {
                requestKill(
                    name: process.name,
                    roots: [process.pid],
                    includeDescendants: false,
                    force: true
                )
            } label: {
                Label("Force Kill Process…", systemImage: "bolt.octagon")
            }

            if group.isExpandable, group.user == currentUser {
                Divider()

                Button(role: .destructive) {
                    requestKill(
                        name: group.name,
                        roots: Set(group.processes.map(\.pid)),
                        includeDescendants: true,
                        force: false
                    )
                } label: {
                    Label("Kill \(group.name) App…", systemImage: "xmark.octagon")
                }

                Button(role: .destructive) {
                    requestKill(
                        name: group.name,
                        roots: Set(group.processes.map(\.pid)),
                        includeDescendants: true,
                        force: true
                    )
                } label: {
                    Label(
                        "Force Kill \(group.name) App…",
                        systemImage: "bolt.octagon"
                    )
                }
            }
        } else {
            Text("Administrator access required")
        }
    }

    private func requestKill(
        name: String,
        roots: Set<Int32>,
        includeDescendants: Bool,
        force: Bool
    ) {
        let targetPIDs = ProcessTerminator.targetPIDs(
            roots: roots,
            in: processes,
            includeDescendants: includeDescendants
        )
        guard !targetPIDs.isEmpty else { return }

        var expectedPaths: [Int32: String] = [:]
        for process in processes where targetPIDs.contains(process.pid) {
            if let path = process.executablePath {
                expectedPaths[process.pid] = path
            }
        }

        activeAlert = .confirm(
            PendingKill(
                name: name,
                pids: targetPIDs,
                expectedPaths: expectedPaths,
                includeDescendants: includeDescendants,
                force: force
            )
        )
    }

    private func performKill(_ target: PendingKill) {
        let result = ProcessTerminator.terminate(
            pids: target.pids,
            signal: target.force ? .force : .terminate,
            expectedExecutablePaths: target.expectedPaths
        )

        onRefresh()

        if !result.failed.isEmpty {
            let message = "Could not terminate \(result.failed.count) process(es). They may be owned by another user or already exited."
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                activeAlert = .error(message)
            }
        }
    }

    private func confirmationMessage(for target: PendingKill) -> String {
        let count = target.pids.count
        let noun = count == 1 ? "process" : "processes"
        if target.includeDescendants {
            return "This will terminate \(count) \(noun), including child processes. This action cannot be undone."
        }
        return "This will terminate this \(noun). This action cannot be undone."
    }

    private func valueCell(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: width, alignment: .trailing)
    }

    private func userCell(_ user: String) -> some View {
        Text(user)
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.leading, 12)
            .frame(width: userWidth, alignment: .leading)
    }

    private func sortButton(
        title: String,
        column: SortColumn,
        width: CGFloat?,
        alignment: Alignment,
        leadingPadding: CGFloat = 0
    ) -> some View {
        Button {
            if sortColumn == column {
                sortAscending.toggle()
            } else {
                sortColumn = column
                switch column {
                case .name, .pid, .user:
                    sortAscending = true
                case .memory, .percent, .threads, .realMemory:
                    sortAscending = false
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))

                if sortColumn == column {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                }
            }
            .foregroundStyle(
                sortColumn == column
                    ? Color.white.opacity(0.88)
                    : Theme.secondaryText
            )
            .padding(.leading, leadingPadding)
            .frame(maxWidth: width ?? .infinity, alignment: alignment)
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(title.lowercased())")
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Theme.tertiaryText)

            Text(errorMessage ?? "Collecting process data…")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noMatchesState: some View {
        VStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Theme.tertiaryText)

            Text("No processes match “\(filter)”")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func isExpanded(_ group: ProcessGroup) -> Bool {
        group.isExpandable
            && (expandedGroups.contains(group.id) || !query.isEmpty)
    }

    private func sortedProcesses(in group: ProcessGroup) -> [ProcessMemory] {
        group.processes.sorted { lhs, rhs in
            sortAscending
                ? processOrderedBefore(lhs, rhs)
                : processOrderedBefore(rhs, lhs)
        }
    }

    private func groupOrderedBefore(_ lhs: ProcessGroup, _ rhs: ProcessGroup) -> Bool {
        switch sortColumn {
        case .name:
            lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        case .memory:
            lhs.totalResidentBytes < rhs.totalResidentBytes
        case .percent:
            groupPercentValue(lhs) < groupPercentValue(rhs)
        case .threads:
            (lhs.totalThreads ?? 0) < (rhs.totalThreads ?? 0)
        case .pid:
            lhs.mainProcess.pid < rhs.mainProcess.pid
        case .user:
            lhs.user.localizedStandardCompare(rhs.user) == .orderedAscending
        case .realMemory:
            (lhs.totalPhysicalFootprintBytes ?? 0) < (rhs.totalPhysicalFootprintBytes ?? 0)
        }
    }

    private func processOrderedBefore(_ lhs: ProcessMemory, _ rhs: ProcessMemory) -> Bool {
        switch sortColumn {
        case .name:
            lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        case .memory:
            lhs.residentBytes < rhs.residentBytes
        case .percent:
            processPercentValue(lhs) < processPercentValue(rhs)
        case .threads:
            (lhs.threadCount ?? 0) < (rhs.threadCount ?? 0)
        case .pid:
            lhs.pid < rhs.pid
        case .user:
            lhs.user.localizedStandardCompare(rhs.user) == .orderedAscending
        case .realMemory:
            (lhs.physicalFootprintBytes ?? 0) < (rhs.physicalFootprintBytes ?? 0)
        }
    }

    private func groupMemoryPercent(_ group: ProcessGroup) -> String {
        guard physicalBytes > 0 else { return "—" }
        let percent = Double(group.totalResidentBytes) / Double(physicalBytes) * 100
        return percentString(percent)
    }

    private func processMemoryPercent(_ process: ProcessMemory) -> String {
        guard physicalBytes > 0 else { return "—" }
        let percent = Double(process.residentBytes) / Double(physicalBytes) * 100
        return percentString(percent)
    }

    private func groupPercentValue(_ group: ProcessGroup) -> Double {
        switch mode {
        case .memory:
            guard physicalBytes > 0 else { return 0 }
            return Double(group.totalResidentBytes) / Double(physicalBytes) * 100
        case .cpu:
            return group.totalCPUPercent
        }
    }

    private func processPercentValue(_ process: ProcessMemory) -> Double {
        switch mode {
        case .memory:
            guard physicalBytes > 0 else { return 0 }
            return Double(process.residentBytes) / Double(physicalBytes) * 100
        case .cpu:
            return process.cpuPercent
        }
    }

    private func percentString(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        return value.formatted(.number.precision(.fractionLength(1))) + "%"
    }
}

private enum ProcessRow: Identifiable {
    case group(ProcessGroup)
    case process(ProcessGroup, ProcessMemory)

    var id: String {
        switch self {
        case .group(let group):
            "group:\(group.id)"
        case .process(_, let process):
            "process:\(process.pid)"
        }
    }
}

private struct PendingKill: Identifiable {
    let id = UUID()
    let name: String
    let pids: Set<Int32>
    let expectedPaths: [Int32: String]
    let includeDescendants: Bool
    let force: Bool
}

private enum TableAlert: Identifiable {
    case confirm(PendingKill)
    case error(String)

    var id: String {
        switch self {
        case .confirm(let target):
            "confirm-\(target.id)"
        case .error(let message):
            "error-\(message)"
        }
    }
}
