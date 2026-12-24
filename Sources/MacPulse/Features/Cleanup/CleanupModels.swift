import SwiftUI

struct CleanupTaskItem: Identifiable {
    let title: String
    let symbol: String

    var id: String { title }
}

struct CleanupResult: Identifiable {
    let title: String
    let amount: String
    let description: String
    let symbol: String
    let secondarySymbols: [String]
    let category: CleanupCategory
    let canClean: Bool

    var id: String { title }
}

enum CleanupCategory: String, CaseIterable, Identifiable {
    case cleanup
    case protection
    case performance
    case applications
    case clutter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cleanup: "Cleanup"
        case .protection: "Protection"
        case .performance: "Performance"
        case .applications: "Applications"
        case .clutter: "My Clutter"
        }
    }

    var symbol: String {
        switch self {
        case .cleanup: "sparkles"
        case .protection: "hand.raised.fill"
        case .performance: "bolt.fill"
        case .applications: "xmark"
        case .clutter: "folder.fill"
        }
    }

    var accent: Color {
        switch self {
        case .cleanup: Color(red: 0.36, green: 0.86, blue: 0.42)
        case .protection: Color(red: 0.60, green: 0.45, blue: 0.98)
        case .performance: Color(red: 1.00, green: 0.56, blue: 0.24)
        case .applications: Color(red: 0.66, green: 0.45, blue: 0.98)
        case .clutter: Color(red: 0.95, green: 0.38, blue: 0.86)
        }
    }

    var iconColors: [Color] {
        switch self {
        case .cleanup:
            [Color(red: 0.58, green: 0.96, blue: 0.46), Color(red: 0.06, green: 0.38, blue: 0.17)]
        case .protection:
            [Color(red: 0.80, green: 0.74, blue: 1.00), Color(red: 0.24, green: 0.16, blue: 0.54)]
        case .performance:
            [Color(red: 1.00, green: 0.78, blue: 0.48), Color(red: 0.52, green: 0.14, blue: 0.06)]
        case .applications:
            [Color(red: 0.76, green: 0.66, blue: 1.00), Color(red: 0.26, green: 0.10, blue: 0.52)]
        case .clutter:
            [Color(red: 0.56, green: 0.96, blue: 0.86), Color(red: 0.04, green: 0.30, blue: 0.30)]
        }
    }

    var backgroundColors: [Color] {
        switch self {
        case .cleanup:
            [Color(red: 0.05, green: 0.34, blue: 0.28), Color(red: 0.01, green: 0.08, blue: 0.09)]
        case .protection:
            [Color(red: 0.30, green: 0.10, blue: 0.44), Color(red: 0.06, green: 0.01, blue: 0.13)]
        case .performance:
            [Color(red: 0.62, green: 0.20, blue: 0.05), Color(red: 0.20, green: 0.03, blue: 0.01)]
        case .applications:
            [Color(red: 0.34, green: 0.09, blue: 0.46), Color(red: 0.08, green: 0.01, blue: 0.15)]
        case .clutter:
            [Color(red: 0.03, green: 0.34, blue: 0.32), Color(red: 0.01, green: 0.09, blue: 0.10)]
        }
    }

    var overviewResult: String {
        self == .cleanup ? "29,5 GB of junk" : "No result"
    }

    var overviewStatus: String {
        self == .cleanup ? "to clean" : "stopped"
    }

    var tagline: String {
        switch self {
        case .cleanup:
            "Free up space by clearing out files you no longer need."
        case .protection:
            "Keep your Mac safe from malware and privacy risks."
        case .performance:
            "Keep your Mac in top shape with recommended maintenance."
        case .applications:
            "Remove apps you no longer use and their leftovers."
        case .clutter:
            "Find duplicates and files scattered around your Mac."
        }
    }

    var scanSubtitle: String {
        switch self {
        case .clutter:
            "Looking for duplicates and potentially unneeded files."
        case .cleanup:
            "Looking for junk files and other unneeded items."
        case .protection:
            "Checking your Mac for malware and privacy risks."
        case .performance:
            "Checking maintenance, login and background items."
        case .applications:
            "Looking for unused apps and their leftovers."
        }
    }

    var tasks: [CleanupTaskItem] {
        switch self {
        case .cleanup:
            [
                CleanupTaskItem(title: "System Junk", symbol: "gearshape.fill"),
                CleanupTaskItem(title: "Trash Bins", symbol: "trash.fill"),
                CleanupTaskItem(title: "Large & Old Files", symbol: "doc.fill"),
            ]
        case .protection:
            [
                CleanupTaskItem(title: "Malware Removal", symbol: "shield.lefthalf.filled"),
                CleanupTaskItem(title: "Privacy", symbol: "lock.fill"),
                CleanupTaskItem(title: "Security Audit", symbol: "checkmark.shield.fill"),
            ]
        case .performance:
            [
                CleanupTaskItem(title: "Maintenance Tasks", symbol: "wrench.and.screwdriver.fill"),
                CleanupTaskItem(title: "Login Items", symbol: "power"),
                CleanupTaskItem(title: "Background Items", symbol: "gearshape.2.fill"),
            ]
        case .applications:
            [
                CleanupTaskItem(title: "Uninstaller", symbol: "xmark.bin.fill"),
                CleanupTaskItem(title: "Leftovers", symbol: "archivebox.fill"),
                CleanupTaskItem(title: "Updates", symbol: "arrow.triangle.2.circlepath"),
            ]
        case .clutter:
            [
                CleanupTaskItem(title: "Duplicates", symbol: "doc.on.doc.fill"),
                CleanupTaskItem(title: "Similar Photos", symbol: "photo.on.rectangle"),
                CleanupTaskItem(title: "Large Files", symbol: "externaldrive.fill"),
            ]
        }
    }
}

enum CleanupMockData {
    static let totalJunk = "218 GB"

    static let results: [CleanupResult] = [
        CleanupResult(
            title: "System Junk",
            amount: "29,5 GB",
            description: "Clean up all of the unneeded files generated by your system and applications.",
            symbol: "gearshape.fill",
            secondarySymbols: ["gearshape.fill", "person.crop.circle.fill", "doc.fill"],
            category: .cleanup,
            canClean: true
        ),
        CleanupResult(
            title: "AI Clutter",
            amount: "59,2 GB",
            description: "",
            symbol: "sparkles",
            secondarySymbols: [],
            category: .clutter,
            canClean: false
        ),
        CleanupResult(
            title: "Trash Bins",
            amount: "900 MB",
            description: "",
            symbol: "trash.fill",
            secondarySymbols: [],
            category: .cleanup,
            canClean: true
        ),
        CleanupResult(
            title: "Extra Binaries",
            amount: "1,8 GB",
            description: "",
            symbol: "shippingbox.fill",
            secondarySymbols: [],
            category: .applications,
            canClean: false
        ),
        CleanupResult(
            title: "Xcode Junk",
            amount: "105 GB",
            description: "",
            symbol: "hammer.fill",
            secondarySymbols: [],
            category: .applications,
            canClean: false
        ),
    ]
}
