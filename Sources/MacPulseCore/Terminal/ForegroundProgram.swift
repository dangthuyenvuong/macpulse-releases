import Darwin
import Foundation

/// The program a terminal is showing, to name its tab after.
public enum ForegroundProgram {
    /// Nil while the shell itself has the terminal.
    public static func name(ofShell pid: pid_t) -> String? {
        guard pid > 1, let shell = info(pid) else { return nil }
        let group = pid_t(bitPattern: shell.e_tpgid)
        guard group > 1, group != pid_t(bitPattern: shell.pbi_pgid) else { return nil }
        return name(arguments: arguments(of: group))
    }

    /// Runtimes say little by themselves, so the script is named too. Other
    /// arguments are left out: they may hold passwords or tokens.
    static func name(arguments: [String]) -> String? {
        guard let first = arguments.first, !first.isEmpty else { return nil }
        // Tools such as npm replace their arguments with a title, spaces included.
        var name = first.hasPrefix("/") || !first.contains(" ")
            ? (first as NSString).lastPathComponent : first
        if name.hasPrefix("-") { name.removeFirst() }

        let runtime = name.lowercased()
        if ["node", "ruby", "deno", "bun", "bash", "sh", "zsh"].contains(runtime) || runtime.hasPrefix("python") {
            for argument in arguments.dropFirst() {
                // What follows is code, not a file or module name.
                if argument == "-c" || argument == "-e" { break }
                if argument.isEmpty || argument.hasPrefix("-") { continue }
                name += " " + (argument as NSString).lastPathComponent
                break
            }
        }
        return name.isEmpty ? nil : String(name.prefix(40))
    }

    private static func info(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return [] }

        // The count, the executable's path, padding, then each argument.
        let count = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = 4
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while index < size, arguments.count < min(Int(count), 16) {
            let end = buffer[index..<size].firstIndex(of: 0) ?? size
            arguments.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return arguments
    }
}
