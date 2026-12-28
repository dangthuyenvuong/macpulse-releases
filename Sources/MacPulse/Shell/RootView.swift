import Foundation
import SwiftUI

struct RootView: View {
    @State private var selection: RailSelection = RootView.initialSelection()
    private let websites = WebsitesModel.shared
    @State private var projects = ProjectsViewModel.shared

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(selection: $selection)
                .frame(width: SidebarView.width)

            Rectangle()
                .fill(Theme.divider)
                .frame(width: 1)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The Projects chat view already has the app in place.
        .overlay { ChatBubble(isHidden: selection == .screen(.projects) && projects.chatApp != nil) }
        .overlay(alignment: .bottomTrailing) {
            VStack(alignment: .trailing, spacing: 0) {
                ButtonRunBanner(model: projects) { selection = .screen(.projects) }
                UpdateBanner()
            }
        }
        .background(Theme.windowBackground)
        .background(WindowCloseGuard())
        .background(TitleBarDoubleClick())
        .background(TrafficLights())
        .ignoresSafeArea(.container, edges: .top)
        .tooltipHost()
        .preferredColorScheme(.dark)
        .onChange(of: selection) { _, value in
            AppStateController.shared.state.section = value.rawValue
        }
    }

    @ViewBuilder
    private var content: some View {
        switch selection {
        case .screen(.cleanup):
            CleanupView()
        case .screen(.skills):
            SkillsView()
        case .screen(.projects):
            ProjectsView(model: projects)
        case .screen(.activityMonitor):
            ActivityMonitorView()
        case .website(let id):
            if let website = websites.website(id) {
                WebsiteView(website: website)
            } else {
                ActivityMonitorView()
            }
        }
    }

    private static func initialSelection() -> RailSelection {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["MACPULSE_INITIAL_SECTION"]?
            .lowercased() {
        case "cleanup": return .screen(.cleanup)
        case "skills": return .screen(.skills)
        case "projects": return .screen(.projects)
        case "activitymonitor": return .screen(.activityMonitor)
        default: break
        }
        #endif
        return AppStateController.shared.state.section.flatMap(RailSelection.init)
            ?? .screen(.activityMonitor)
    }
}
