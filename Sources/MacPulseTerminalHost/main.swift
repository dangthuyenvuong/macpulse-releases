import Darwin
import Foundation
import MacPulseCore

// Keeps the Projects terminals running while MacPulse is closed. The app starts
// it with the socket path and it leaves when it has nothing left to keep.
guard CommandLine.arguments.count == 2 else { exit(64) }

signal(SIGPIPE, SIG_IGN)
signal(SIGHUP, SIG_IGN)
_ = chdir("/")

let server = TerminalHostServer(path: CommandLine.arguments[1]) { exit(0) }
guard server.start() else { exit(1) }
dispatchMain()
