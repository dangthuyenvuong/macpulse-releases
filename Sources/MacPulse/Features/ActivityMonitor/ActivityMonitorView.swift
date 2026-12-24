import Foundation
import MacPulseCore
import SwiftUI

struct ActivityMonitorView: View {
    @State private var section: ActivitySection = Self.initialSection()
    @State private var searchText = AppStateController.shared.state.activity?.search ?? ""
    @State private var memoryModel = MemoryViewModel()
    @State private var cpuModel = CPUViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabBar

            Group {
                switch section {
                case .memory:
                    MemoryDashboardView(model: memoryModel, searchText: $searchText)
                case .cpu:
                    CPUView(model: cpuModel, searchText: $searchText)
                case .disk, .network:
                    PlaceholderSectionView(section: section)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: section) { _, value in
            AppStateController.shared.state.activity = saved(tab: value)
        }
        .onChange(of: searchText) {
            AppStateController.shared.state.activity = saved(tab: section)
        }
        .task(id: section) {
            switch section {
            case .memory:
                await memoryModel.run()
            case .cpu:
                await cpuModel.run()
            case .disk, .network:
                break
            }
        }
    }

    private static func initialSection() -> ActivitySection {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MACPULSE_INITIAL_TAB"]?
            .lowercased() {
        case "cpu": return .cpu
        case "disk": return .disk
        case "network": return .network
        case "memory": return .memory
        default: break
        }
        #endif
        return AppStateController.shared.state.activity?.tab.flatMap(ActivitySection.init) ?? .memory
    }

    private func saved(tab: ActivitySection) -> AppState.Activity {
        var activity = AppStateController.shared.state.activity ?? AppState.Activity()
        activity.tab = tab.rawValue
        activity.search = searchText
        return activity
    }

    private var isLive: Bool {
        switch section {
        case .memory: memoryModel.isSampling
        case .cpu: cpuModel.isSampling
        case .disk, .network: false
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("Activity Monitor")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)

            Spacer()

            LiveBadge(isLive: isLive)
        }
        .padding(.horizontal, 28)
        .padding(.top, 40)
        .padding(.bottom, 12)
    }

    private var tabBar: some View {
        HStack(spacing: 12) {
            tabPicker

            Spacer(minLength: 12)

            SearchField(placeholder: "Search apps or processes", text: $searchText)
                .frame(width: 240)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 14)
    }

    private var tabPicker: some View {
        HStack(spacing: 2) {
            ForEach(ActivitySection.allCases) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        section = item
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.system(size: 11, weight: .medium))
                        Text(item.title)
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(section == item ? Color.white : Theme.secondaryText)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background {
                        if section == item {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Theme.cardBackgroundStrong)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                                }
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.22))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.05), lineWidth: 1)
        }
    }
}

private struct LiveBadge: View {
    let isLive: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isLive ? Theme.green : Theme.tertiaryText)
                .frame(width: 6, height: 6)

            Text(isLive ? "Live · 1s" : "Paused")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isLive ? Theme.secondaryText : Theme.tertiaryText)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background {
            Capsule()
                .fill(Color.white.opacity(0.055))
        }
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.055), lineWidth: 1)
        }
    }
}
