import MacPulseCore
import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case activityMonitor
    case cleanup
    case skills
    case projects

    var id: String { rawValue }

    var title: String {
        switch self {
        case .activityMonitor: "Activity Monitor"
        case .cleanup: "Cleanup"
        case .skills: "Skills"
        case .projects: "Dự án"
        }
    }

    var icon: String {
        switch self {
        case .activityMonitor: "waveform.path.ecg"
        case .cleanup: "sparkles"
        case .skills: "puzzlepiece.extension.fill"
        case .projects: "folder.fill"
        }
    }

    var iconColors: [Color] {
        switch self {
        case .activityMonitor:
            [Theme.iconBlue, Theme.iconBlue.opacity(0.72)]
        case .cleanup:
            [
                Color(red: 0.82, green: 0.38, blue: 0.98),
                Color(red: 0.42, green: 0.14, blue: 0.70),
            ]
        case .skills:
            [
                Color(red: 0.36, green: 0.82, blue: 0.72),
                Color(red: 0.08, green: 0.44, blue: 0.52),
            ]
        case .projects:
            [
                Color(red: 0.98, green: 0.62, blue: 0.24),
                Color(red: 0.72, green: 0.34, blue: 0.08),
            ]
        }
    }
}

/// What the rail points at: a built-in screen or a pinned website.
enum RailSelection: Hashable {
    case screen(SidebarItem)
    case website(UUID)

    private static let websitePrefix = "website:"

    var rawValue: String {
        switch self {
        case .screen(let item): item.rawValue
        case .website(let id): Self.websitePrefix + id.uuidString
        }
    }

    init?(_ rawValue: String) {
        if let item = SidebarItem(rawValue: rawValue) {
            self = .screen(item)
        } else if rawValue.hasPrefix(Self.websitePrefix),
                  let id = UUID(uuidString: String(rawValue.dropFirst(Self.websitePrefix.count))) {
            self = .website(id)
        } else {
            return nil
        }
    }
}

/// The application rail: one icon per screen with its name below.
struct SidebarView: View {
    /// Just wide enough for the window's traffic lights.
    static let width: CGFloat = 68

    @Binding var selection: RailSelection
    private let websites = WebsitesModel.shared
    @State private var isShowingCreate = false
    @State private var removeTarget: Website?

    var body: some View {
        VStack(spacing: 4) {
            // Room for the window's traffic lights.
            Color.clear.frame(height: 40)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(SidebarItem.allCases) { item in
                        SidebarRailButton(
                            title: item.title,
                            isSelected: selection == .screen(item)
                        ) {
                            SidebarItemIcon(item: item)
                        } action: {
                            selection = .screen(item)
                        }
                    }

                    ForEach(websites.websites) { website in
                        SidebarRailButton(
                            title: website.name,
                            isSelected: selection == .website(website.id)
                        ) {
                            WebsiteIcon(name: website.name, data: website.icon, size: 28)
                        } action: {
                            selection = .website(website.id)
                        }
                        .contextMenu {
                            Button("Tải lại") { websites.page(for: website).reload() }
                            Button("Mở trong trình duyệt") { NSWorkspace.shared.open(website.url) }
                            Toggle("Đăng nhập Google qua trình duyệt", isOn: Binding(
                                get: { website.browserSignIn == true },
                                set: { websites.setBrowserSignIn($0, for: website.id) }
                            ))
                            Divider()
                            Button("Gỡ khỏi thanh ứng dụng", role: .destructive) { removeTarget = website }
                        }
                    }
                }
            }

            if let message = websites.errorMessage {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.yellow)
                    .help(message)
                    .accessibilityLabel(message)
            }

            if let version = AppUpdater.shared.readyVersion {
                IconButton(
                    title: "Khởi động lại để cập nhật \(version)",
                    icon: "arrow.down.circle.fill",
                    iconSize: 17,
                    weight: .medium,
                    tint: .green,
                    side: 32
                ) { AppUpdater.shared.restartToUpdate() }
            }

            IconButton(
                title: "Tạo mới",
                icon: isShowingCreate ? "xmark" : "plus",
                iconSize: 15,
                weight: .medium,
                tint: .white,
                side: 32,
                isActive: isShowingCreate
            ) { isShowingCreate.toggle() }
            .popover(isPresented: $isShowingCreate, arrowEdge: .trailing) {
                CreateMenu(
                    onWebsite: {
                        isShowingCreate = false
                        AddWebsiteWindow.show { website in
                            websites.add(website)
                            selection = .website(website.id)
                        }
                    },
                    onWorkManagement: {
                        isShowingCreate = false
                        selection = .website(websites.addPreset(.workManagement))
                    }
                )
            }
            .padding(.bottom, 12)
        }
        .frame(maxHeight: .infinity)
        .background(Theme.sidebarBackground)
        .alert(
            "Gỡ website?",
            isPresented: Binding(
                get: { removeTarget != nil },
                set: { if !$0 { removeTarget = nil } }
            ),
            presenting: removeTarget
        ) { website in
            Button("Gỡ", role: .destructive) {
                if selection == .website(website.id) { selection = .screen(.activityMonitor) }
                websites.remove(website.id)
            }
            Button("Hủy", role: .cancel) {}
        } message: { website in
            Text("“\(website.name)” sẽ bị gỡ khỏi thanh ứng dụng.")
        }
    }
}

private struct CreateMenu: View {
    let onWebsite: () -> Void
    let onWorkManagement: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tạo mới")
                .font(.system(size: 14, weight: .bold))
                .padding(.horizontal, 10)

            VStack(spacing: 2) {
                CreateMenuRow(
                    title: "Website",
                    detail: "Thêm một trang web làm ứng dụng",
                    icon: "globe",
                    color: Theme.iconBlue,
                    action: onWebsite
                )
                CreateMenuRow(
                    title: Website.workManagement.name,
                    detail: "SpaceDev ERP, đăng nhập Google qua trình duyệt",
                    icon: "checklist",
                    color: .green,
                    action: onWorkManagement
                )
            }
        }
        .padding(8)
        .padding(.top, 6)
        .frame(width: 300)
    }
}

private struct CreateMenuRow: View {
    let title: String
    let detail: String
    let icon: String
    let color: Color
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(color.opacity(0.75), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isHovered ? Theme.cardBackgroundStrong : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct SidebarItemIcon: View {
    let item: SidebarItem

    var body: some View {
        Image(systemName: item.icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(
                LinearGradient(colors: item.iconColors, startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
    }
}

private struct SidebarRailButton<Icon: View>: View {
    let title: String
    let isSelected: Bool
    @ViewBuilder let icon: Icon
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                icon
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 5)
            .frame(width: 60)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Theme.selection : isHovered ? Theme.cardBackground : .clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
