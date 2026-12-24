import Darwin

public enum ChildProcesses {
    /// Whether a process has any child: for a shell, a command in the
    /// foreground or a job left in the background.
    public static func exist(of pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        var children = [pid_t](repeating: 0, count: 16)
        let count = children.withUnsafeMutableBytes { buffer in
            proc_listchildpids(pid, buffer.baseAddress, Int32(buffer.count))
        }
        return count > 0
    }
}

public enum ProcessWorkingDirectory {
    public static func of(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }
}
