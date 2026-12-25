import Darwin
import Foundation

public struct GitError: LocalizedError, Equatable {
    /// What git printed, which says best what went wrong.
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// Lets the user stop a command, such as a push that hangs on the network.
public final class GitCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool { lock.withLock { cancelled } }

    public func cancel() {
        lock.withLock {
            cancelled = true
            if process?.isRunning == true { process?.terminate() }
        }
    }

    fileprivate func start(_ process: Process) throws {
        try lock.withLock {
            guard !cancelled else { throw GitError("Đã hủy.") }
            try process.run()
            self.process = process
        }
    }
}

struct GitOutput {
    var status: Int32
    var standardOutput: Data
    var standardError: Data
    var isTruncated: Bool

    var text: String { String(decoding: standardOutput, as: UTF8.self) }
    var errorText: String { String(decoding: standardError, as: UTF8.self) }
}

enum GitProcess {
    /// Runs git and blocks until it ends. Nothing can prompt for input: a
    /// missing password fails the command instead of hanging it.
    static func run(
        _ arguments: [String],
        in directory: String,
        input: Data? = nil,
        limit: Int = 4_000_000,
        cancellation: GitCancellation? = nil
    ) throws -> GitOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // A repository's own config must not start a program just by being read.
        process.arguments = ["-C", directory, "-c", "core.fsmonitor=false", "-c", "core.quotepath=false"]
            + arguments
        process.environment = environment()

        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        if let cancellation {
            try cancellation.start(process)
        } else {
            try process.run()
        }

        // Git may exit without reading its input; that must not raise SIGPIPE.
        let writer = stdin.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        DispatchQueue.global(qos: .userInitiated).async {
            if let input { try? writer.write(contentsOf: input) }
            try? writer.close()
        }

        var outputs = [Data(), Data()]
        var isTruncated = false
        var descriptors = [stdout, stderr].map {
            pollfd(fd: $0.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        }
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while descriptors.contains(where: { $0.fd >= 0 }) {
            // A hook may leave a process behind that keeps the pipes open.
            let exited = !process.isRunning
            let ready = poll(&descriptors, nfds_t(descriptors.count), 100)
            if ready <= 0 {
                if exited { break }
                continue
            }
            for index in descriptors.indices where descriptors[index].revents != 0 {
                let count = read(descriptors[index].fd, &buffer, buffer.count)
                if count <= 0 {
                    descriptors[index].fd = -1
                } else if outputs[index].count < limit {
                    outputs[index].append(contentsOf: buffer[0..<min(count, limit - outputs[index].count)])
                } else if !isTruncated {
                    isTruncated = true
                    process.terminate()
                }
            }
        }
        process.waitUntilExit()
        if cancellation?.isCancelled == true { throw GitError("Đã hủy.") }
        return GitOutput(
            status: process.terminationStatus,
            standardOutput: outputs[0],
            standardError: outputs[1],
            isTruncated: isTruncated
        )
    }

    private static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        // Set when the app is started from a git hook; they would redirect every command.
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX"] {
            environment[key] = nil
        }
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_EDITOR"] = "true"
        environment["SSH_ASKPASS"] = "/usr/bin/false"
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        // An app opened from Finder misses Homebrew, where hooks and git-lfs live.
        let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = path + ":/opt/homebrew/bin:/usr/local/bin"
        return environment
    }
}
