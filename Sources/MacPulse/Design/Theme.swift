import MacPulseCore
import SwiftUI

enum Theme {
    static let windowBackground = Color(red: 0.075, green: 0.075, blue: 0.085)
    static let sidebarBackground = Color(red: 0.105, green: 0.105, blue: 0.118)
    static let cardBackground = Color.white.opacity(0.055)
    static let cardBackgroundStrong = Color.white.opacity(0.09)
    static let cardBorder = Color.white.opacity(0.07)
    static let divider = Color.white.opacity(0.075)
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.40)
    /// The orange of Claude Code's star, for chats at work.
    static let chatBusy = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let selection = Color(red: 0.04, green: 0.48, blue: 0.98)
    static let iconBlue = Color(red: 0.12, green: 0.54, blue: 1.0)

    static let green = Color(red: 0.20, green: 0.80, blue: 0.42)
    static let yellow = Color(red: 1.0, green: 0.78, blue: 0.22)
    static let red = Color(red: 1.0, green: 0.29, blue: 0.25)
    static let chartUsed = Color(red: 0.26, green: 0.56, blue: 1.0)
    static let chartCached = Color(red: 0.36, green: 0.84, blue: 0.64)
    static let chartGrid = Color.white.opacity(0.075)
    static let chartPlotBackground = Color.black.opacity(0.16)
    static let segmentInactive = Color.white.opacity(0.10)

    static func pressureColor(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: green
        case .warning: yellow
        case .critical: red
        case .unknown: tertiaryText
        }
    }
}
