import Foundation
import SwiftUI

struct CleanupView: View {
    @State private var model = CleanupViewModel(
        screen: CleanupView.debugState.screen,
        progress: CleanupView.debugState.progress
    )

    var body: some View {
        ZStack {
            background

            Group {
                switch model.screen {
                case .overview:
                    CleanupOverviewView(model: model)
                case .category(let category):
                    CleanupCategoryView(model: model, category: category)
                case .scanning(let category):
                    CleanupScanningView(model: model, category: category)
                case .results:
                    CleanupResultsView(model: model)
                }
            }
            .transition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.35), value: model.screen)
        .onChange(of: model.savedState) { _, value in
            AppStateController.shared.state.cleanup = value
        }
    }

    private var background: some View {
        let palette = backgroundPalette
        return ZStack {
            LinearGradient(
                colors: palette.colors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [palette.highlight.opacity(0.55), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 760
            )

            RadialGradient(
                colors: [palette.highlight.opacity(0.18), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 560
            )
        }
        .ignoresSafeArea()
    }

    private var backgroundPalette: (colors: [Color], highlight: Color) {
        switch model.screen {
        case .overview:
            (
                [
                    Color(red: 0.34, green: 0.05, blue: 0.46),
                    Color(red: 0.16, green: 0.02, blue: 0.26),
                    Color(red: 0.07, green: 0.01, blue: 0.12),
                ],
                Color(red: 0.72, green: 0.22, blue: 0.92)
            )
        case .category(let category):
            (category.backgroundColors, category.accent)
        case .scanning(let category):
            if let category {
                (category.backgroundColors, category.accent)
            } else {
                (
                    [
                        Color(red: 0.03, green: 0.35, blue: 0.32),
                        Color(red: 0.01, green: 0.12, blue: 0.12),
                        Color(red: 0.00, green: 0.05, blue: 0.06),
                    ],
                    Color(red: 0.30, green: 0.90, blue: 0.75)
                )
            }
        case .results:
            (
                [
                    Color(red: 0.28, green: 0.46, blue: 0.05),
                    Color(red: 0.10, green: 0.22, blue: 0.03),
                    Color(red: 0.02, green: 0.07, blue: 0.01),
                ],
                Color(red: 0.55, green: 0.85, blue: 0.20)
            )
        }
    }

    private static var debugState: (screen: CleanupViewModel.Screen, progress: Double) {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        let category = environment["MACPULSE_CLEANUP_CATEGORY"]
            .flatMap(CleanupCategory.init(rawValue:)) ?? .cleanup

        switch environment["MACPULSE_CLEANUP_SCREEN"]?.lowercased() {
        case "category":
            return (.category(category), 0)
        case "scanning":
            return (.scanning(category), 0.45)
        case "results":
            return (.results, 0)
        case "overview":
            return (.overview, 0)
        default:
            break
        }
        #endif
        return (CleanupViewModel.screen(from: AppStateController.shared.state.cleanup), 0)
    }
}
