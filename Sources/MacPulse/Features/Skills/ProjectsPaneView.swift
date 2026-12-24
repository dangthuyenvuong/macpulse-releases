import MacPulseCore
import SwiftUI

struct ProjectsPaneView: View {
    @Bindable var model: SkillsViewModel

    var body: some View {
        Group {
            if let project = model.selectedProject {
                placeholder(project)
            } else {
                list
            }
        }
        .environment(\.locale, Locale(identifier: "vi_VN"))
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dự án")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)

                    Text("\(model.projects.count) dự án đọc được từ provider này")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.secondaryText)
                }

                Spacer()

                DetailActionButton(
                    title: "Làm mới",
                    icon: "arrow.clockwise",
                    isEnabled: !model.isLoadingProjects
                ) {
                    model.loadProjectsIfNeeded(force: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)

            if model.isLoadingProjects && !model.projectsLoaded {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.projectError {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.yellow)
                    Text(error)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.projects.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.projects) { project in
                            row(project)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.cardBackgroundStrong)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.cardBorder, lineWidth: 1)
                    }

                Image(systemName: "folder")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(width: 58, height: 58)

            Text(model.selectedProvider?.projectSources.isEmpty == true
                 ? "Chưa hỗ trợ dự án"
                 : "Chưa tìm thấy dự án")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)

            Text(model.selectedProvider?.projectSources.isEmpty == true
                 ? "Provider này chưa có nguồn dữ liệu dự án đọc được. Hiện hỗ trợ Claude Code, Cursor, Codex và Gemini CLI."
                 : "Provider đã có nguồn dữ liệu nhưng chưa có dự án nào.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ project: ProjectEntry) -> some View {
        Button {
            model.selectProject(project)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.iconBlue.opacity(0.16))

                    Image(systemName: "folder.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.iconBlue)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if let path = project.path {
                        Text(SkillPathFormatter.abbreviated(path))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 3) {
                    if let date = project.lastActivity {
                        Text(date, format: .relative(presentation: .named))
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.tertiaryText)
                    }

                    if project.isApproximate {
                        Text("Suy đoán")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.yellow)
                            .padding(.horizontal, 5)
                            .frame(height: 14)
                            .background {
                                Capsule().fill(Theme.yellow.opacity(0.12))
                            }
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func placeholder(_ project: ProjectEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                model.closeProject()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9, weight: .bold))
                    Text("Danh sách dự án")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                }
            }
            .buttonStyle(.plain)
            .padding(20)

            Spacer()

            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Theme.cardBackgroundStrong)
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Theme.cardBorder, lineWidth: 1)
                        }

                    Image(systemName: "hammer")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(width: 70, height: 70)

                Text(project.name)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)

                if let path = project.path {
                    Text(path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.tertiaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }

                Text("Màn hình chi tiết dự án sẽ có ở bản sau.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity)

            Spacer()
        }
    }
}
