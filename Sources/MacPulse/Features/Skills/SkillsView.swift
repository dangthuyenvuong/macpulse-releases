import MacPulseCore
import SwiftUI

struct SkillsView: View {
    private enum PendingNavigation: Equatable {
        case skill(Skill)
        case provider(String)
        case section(ProviderSubSection)
        case back
    }

    @State private var model = SkillsViewModel()
    @State private var showCreateSheet = false
    @State private var pendingNavigation: PendingNavigation?
    @State private var showUnsavedDialog = false
    @State private var deleteTarget: Skill?
    @State private var outcomeMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            header

            ProviderTabBar(
                providers: model.tabProviders,
                undetected: model.undetectedProviders,
                selection: model.selectedProviderID,
                onSelect: { request(.provider($0)) }
            )

            if let outcomeMessage {
                outcomeBanner(outcomeMessage)
            }

            HStack(spacing: 0) {
                if let provider = model.selectedProvider {
                    ProviderSubSidebar(
                        provider: provider,
                        selection: model.subSection,
                        skillCount: provider.skills.count,
                        configCount: model.configFiles.filter(\.exists).count,
                        projectCount: model.projectsLoaded ? model.projects.count : nil,
                        onSelect: { request(.section($0)) }
                    )

                    Rectangle()
                        .fill(Theme.divider)
                        .frame(width: 1)
                }

                providerContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.windowBackground)
        .task {
            await model.load()
            model.restore(AppStateController.shared.state.skills)
            applyDebugHooks()
        }
        .onChange(of: model.savedState) { _, value in
            if let value {
                AppStateController.shared.state.skills = value
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            CreateSkillSheet(model: model)
        }
        .alert(
            "Xóa skill?",
            isPresented: deleteAlertBinding,
            presenting: deleteTarget
        ) { skill in
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) {
                performDelete(skill)
            }
        } message: { skill in
            Text(deleteMessage(skill))
        }
        .confirmationDialog(
            "Thay đổi chưa lưu",
            isPresented: $showUnsavedDialog,
            titleVisibility: .visible
        ) {
            Button("Lưu") {
                Task {
                    if await model.save(), let pendingNavigation {
                        perform(pendingNavigation)
                    }
                    pendingNavigation = nil
                }
            }
            Button("Bỏ thay đổi", role: .destructive) {
                model.cancelEditing()
                if let pendingNavigation {
                    perform(pendingNavigation)
                }
                pendingNavigation = nil
            }
            Button("Ở lại", role: .cancel) {
                pendingNavigation = nil
            }
        } message: {
            Text("Bạn có thay đổi chưa lưu trong skill đang mở.")
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Skills")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)

                Text("\(model.totalSkillCount) skill · \(model.detectedProviderCount) provider")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }

            Spacer()

            DetailActionButton(
                title: "Làm mới",
                icon: "arrow.clockwise",
                isEnabled: !model.isLoading && !model.isEditing
            ) {
                Task { await model.load() }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 40)
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private var providerContent: some View {
        if let provider = model.selectedProvider {
            switch model.subSection {
            case .skills:
                if let skill = model.selectedSkill {
                    SkillDetailView(
                        model: model,
                        skill: skill,
                        onBack: { request(.back) },
                        onDelete: requestDelete
                    )
                } else {
                    ProviderSkillsPane(
                        model: model,
                        provider: provider,
                        onOpen: { request(.skill($0)) },
                        onCreate: { showCreateSheet = true },
                        onDelete: requestDelete
                    )
                }
            case .config:
                ConfigViewerView(model: model)
            case .projects:
                ProjectsPaneView(model: model)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 28, weight: .medium))
                Text("Chọn một provider")
                    .font(.system(size: 14, weight: .semibold))
                Text("Chọn tab provider ở phía trên để xem skill, cấu hình và dự án.")
                    .font(.system(size: 11.5))
            }
            .foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func outcomeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .semibold))
            Text(message)
                .font(.system(size: 11.5))
                .lineLimit(2)
            Spacer(minLength: 8)
            IconButton(title: "Đóng", icon: "xmark", iconSize: 9, weight: .bold, side: 20) {
                outcomeMessage = nil
            }
        }
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.055))
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )
    }

    // MARK: - Navigation requests

    private func request(_ navigation: PendingNavigation) {
        if model.isDirty {
            pendingNavigation = navigation
            showUnsavedDialog = true
        } else {
            perform(navigation)
        }
    }

    private func perform(_ navigation: PendingNavigation) {
        switch navigation {
        case .skill(let skill):
            model.openSkill(skill)
        case .provider(let id):
            model.selectProvider(id)
        case .section(let section):
            model.selectSection(section)
        case .back:
            model.closeSkill()
        }
    }

    // MARK: - Delete

    private func requestDelete(_ skill: Skill) {
        guard !skill.isReadOnly else { return }
        deleteTarget = skill
    }

    private func performDelete(_ skill: Skill) {
        Task {
            let outcome = await model.delete(skill)
            switch outcome {
            case .trashed(let url):
                outcomeMessage = "Đã chuyển “\(skill.name)” vào Thùng rác (\(SkillPathFormatter.abbreviated(url.path)))."
            case .removedLink:
                outcomeMessage = "Đã gỡ liên kết “\(skill.name)”. Bản gốc vẫn còn."
            case .blocked(let reason):
                outcomeMessage = reason
            case .failed(let reason):
                outcomeMessage = "Không xóa được: \(reason)"
            }
            deleteTarget = nil
        }
    }

    private func deleteMessage(_ skill: Skill) -> String {
        if skill.isLinked {
            return "“\(skill.name)” là một liên kết. Chỉ liên kết sẽ được gỡ bỏ, bản gốc vẫn còn nguyên."
        }
        return "“\(skill.name)” sẽ được chuyển vào Thùng rác. Bạn vẫn có thể khôi phục từ Thùng rác."
    }

    // MARK: - Debug hooks

    private func applyDebugHooks() {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment

        if let providerID = environment["MACPULSE_SKILLS_PROVIDER"] {
            model.selectProvider(providerID)
        }

        if let raw = environment["MACPULSE_SKILLS_SECTION"]?.lowercased(),
           let section = ProviderSubSection(rawValue: raw) {
            model.selectSection(section)
        }

        if let search = environment["MACPULSE_SKILLS_SEARCH"] {
            model.searchText = search
        }

        if let query = environment["MACPULSE_SKILLS_SELECT"],
           let skill = model.selectedProvider?.skills.first(where: {
               $0.name == query || $0.id == query
           }) {
            model.openSkill(skill)
        }

        if let query = environment["MACPULSE_SKILLS_PROJECT"] {
            Task {
                for _ in 0..<60 {
                    if model.projectsLoaded { break }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                if let project = model.projects.first(where: {
                    $0.name == query || $0.path == query
                }) {
                    model.selectProject(project)
                }
            }
        }

        switch environment["MACPULSE_SKILLS_MODE"]?.lowercased() {
        case "edit":
            Task {
                for _ in 0..<40 {
                    if model.document != nil { break }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                model.beginEditing()
            }
        case "create":
            showCreateSheet = true
        default:
            break
        }
        #endif
    }
}
