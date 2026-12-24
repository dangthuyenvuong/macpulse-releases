import Foundation

/// Parses `/bin/ps -axo pid=,ppid=,user=,rss=,pcpu=,comm=` output.
/// `rss` is reported in KiB and `pcpu` is a percentage.
public enum ProcessListParser {
    public static func parse(_ output: String) -> [ProcessMemory] {
        output
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap(parseLine)
            .filter { $0.residentBytes > 0 }
            .sorted { $0.residentBytes > $1.residentBytes }
    }

    private static func parseLine(_ line: Substring) -> ProcessMemory? {
        let fields = line.split(
            separator: " ",
            maxSplits: 5,
            omittingEmptySubsequences: true
        )
        guard fields.count == 6,
              let pid = Int32(fields[0]),
              let parentPID = Int32(fields[1]),
              let rssKiB = UInt64(fields[3])
        else {
            return nil
        }

        let user = String(fields[2])
        let cpuPercent = Double(fields[4]) ?? 0
        let command = String(fields[5])
        let name = displayName(for: command)
        guard !name.isEmpty else { return nil }

        return ProcessMemory(
            pid: pid,
            parentPID: parentPID,
            name: name,
            residentBytes: rssKiB * 1024,
            cpuPercent: cpuPercent,
            user: user,
            executablePath: command.hasPrefix("/") ? command : nil
        )
    }

    private static func displayName(for command: String) -> String {
        guard command.contains("/") else { return command }
        return URL(fileURLWithPath: command).lastPathComponent
    }
}
