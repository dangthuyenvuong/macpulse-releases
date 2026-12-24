import Foundation

/// Groups processes that belong to the same outermost application bundle.
/// Command-line processes without an `.app` ancestor intentionally stay loose.
public enum ProcessGrouping {
    public static func group(_ processes: [ProcessMemory]) -> [ProcessGroup] {
        var buckets: [String: (appBundlePath: String?, processes: [ProcessMemory])] = [:]

        for process in processes {
            let bundlePath = AppBundlePath.outermostBundlePath(
                for: process.executablePath
            )
            let key = bundlePath ?? "pid:\(process.pid)"
            buckets[key, default: (bundlePath, [])].processes.append(process)
        }

        return buckets.map { key, bucket in
            let main = mainProcess(
                in: bucket.processes,
                appBundlePath: bucket.appBundlePath
            )
            let name = bucket.appBundlePath
                .map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                ?? main.name

            return ProcessGroup(
                id: key,
                name: name,
                appBundlePath: bucket.appBundlePath,
                processes: bucket.processes.sorted {
                    $0.residentBytes > $1.residentBytes
                },
                mainProcess: main
            )
        }
        .sorted { $0.totalResidentBytes > $1.totalResidentBytes }
    }

    private static func mainProcess(
        in processes: [ProcessMemory],
        appBundlePath: String?
    ) -> ProcessMemory {
        let sorted = processes.sorted { $0.pid < $1.pid }

        guard let appBundlePath else {
            return sorted[0]
        }

        let appExecutablePrefix = appBundlePath + "/Contents/MacOS/"
        if let main = sorted.first(where: {
            $0.executablePath?.hasPrefix(appExecutablePrefix) == true
        }) {
            return main
        }

        return sorted[0]
    }
}

public enum AppBundlePath {
    /// Returns the first (outermost) `.app` component in an executable path.
    /// Browser and Electron helpers often contain a nested helper `.app`; grouping
    /// must walk from the root so those helpers join the actual parent application.
    public static func outermostBundlePath(for executablePath: String?) -> String? {
        guard let executablePath, executablePath.hasPrefix("/") else {
            return nil
        }

        let components = URL(fileURLWithPath: executablePath).pathComponents
        var url = URL(fileURLWithPath: "/")

        for component in components.dropFirst() {
            url.appendPathComponent(component)
            if component.hasSuffix(".app") {
                return url.path
            }
        }

        return nil
    }
}

public struct ProcessGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let appBundlePath: String?
    public let processes: [ProcessMemory]
    public let mainProcess: ProcessMemory

    public init(
        id: String,
        name: String,
        appBundlePath: String?,
        processes: [ProcessMemory],
        mainProcess: ProcessMemory
    ) {
        self.id = id
        self.name = name
        self.appBundlePath = appBundlePath
        self.processes = processes
        self.mainProcess = mainProcess
    }

    public var processCount: Int {
        processes.count
    }

    public var isExpandable: Bool {
        processes.count > 1
    }

    public var totalResidentBytes: UInt64 {
        processes.reduce(0) { partial, process in
            let (sum, overflow) = partial.addingReportingOverflow(process.residentBytes)
            return overflow ? UInt64.max : sum
        }
    }

    public var totalCPUPercent: Double {
        processes.reduce(0) { $0 + $1.cpuPercent }
    }

    public var totalThreads: Int? {
        sumOptional(processes.map(\.threadCount))
    }

    public var totalPhysicalFootprintBytes: UInt64? {
        sumOptional(processes.map(\.physicalFootprintBytes))
    }

    public var user: String {
        mainProcess.user
    }

    private func sumOptional<T: BinaryInteger>(_ values: [T?]) -> T? {
        guard !values.isEmpty, values.allSatisfy({ $0 != nil }) else {
            return nil
        }
        return values.compactMap { $0 }.reduce(0, +)
    }
}
