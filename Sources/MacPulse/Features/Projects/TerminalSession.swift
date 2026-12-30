import AppKit
import MacPulseCore
import Observation
import SwiftTerm

/// One shell, run by the terminal host so it outlives the app. The AppKit view
/// is kept here, not by SwiftUI, so its scrollback survives switching tabs,
/// projects or sidebar items.
@MainActor
@Observable
final class TerminalSession: Identifiable {
    let id: UUID
    /// The name the user gave it, if any.
    private(set) var customName: String?
    /// The Claude Code chat opened here, and when.
    var claudeSessionID: String?
    @ObservationIgnored var claudeStartedAt = Date.distantPast
    /// Whether its tab is showing the name field.
    var isRenaming = false
    /// Whether a command is running, as of the last check.
    private(set) var isRunning = false
    /// The program a plain terminal is showing, as of the last check.
    private(set) var program: String?
    /// Orders and tells apart terminals; not part of the name.
    let number: Int
    private(set) var icon: String?
    private(set) var color: String?
    private(set) var group: String?
    private(set) var isExited = false

    @ObservationIgnored let view: InputTrackingTerminalView
    @ObservationIgnored private let previousOutput: String
    @ObservationIgnored private var relay: TerminalViewRelay?

    @ObservationIgnored private let startDirectory: String
    @ObservationIgnored let taskName: String?
    @ObservationIgnored private let shellName: String
    /// The run button that opened this terminal.
    @ObservationIgnored let runItemID: String?
    @ObservationIgnored var launchFile: String?
    /// nil for other terminals, false while building or when hot reload is unavailable.
    var flutterReady: Bool?
    @ObservationIgnored private var flutterOutput = Data()

    var restartReady = false

    func sendFlutter(_ action: FlutterAction) {
        guard flutterReady != nil, !isAwaitingClose, hasRunningCommand,
              action == .restart ? restartReady : flutterReady == true else { return }
        // Flutter reads single keystrokes in raw mode. Do not submit a shell line.
        TerminalConnection.shared.input(id, action.input)
    }

    /// 0 until the host has started the shell.
    @ObservationIgnored private var shellPid: pid_t = 0
    /// A task terminal with nothing left running, which ⌃C now closes.
    private(set) var isAwaitingClose = false
    /// Called when ⌃C should remove a task terminal.
    @ObservationIgnored var onCloseRequested: (() -> Void)?
    @ObservationIgnored private var idleWatch: Task<Void, Never>?
    /// ⌃C has stopped a command here, so the next one may close at once.
    @ObservationIgnored private var hasStoppedCommand = false

    /// Starts a new shell. `previousOutput` is shown above it; its commands are
    /// not rerun.
    init(
        metadata: TerminalMetadata,
        directory: String,
        previousOutput: String = "",
        extraEnvironment: [String: String] = [:]
    ) {
        let environment = ProcessInfo.processInfo.environment
        let shell = environment["SHELL"] ?? "/bin/zsh"
        let shellName = URL(fileURLWithPath: shell).lastPathComponent

        id = UUID()
        number = metadata.number
        icon = metadata.icon
        color = metadata.color
        group = metadata.group
        taskName = metadata.taskName
        runItemID = metadata.runItemID
        self.shellName = shellName
        startDirectory = directory
        self.previousOutput = previousOutput
        view = Self.makeView()
        connect()

        var child = environment.merging(extraEnvironment) { $1 }
        child["TERM"] = "xterm-256color"
        child["COLORTERM"] = "truecolor"
        if child["LANG"] == nil { child["LANG"] = "en_US.UTF-8" }

        if !previousOutput.isEmpty {
            view.feed(text: previousOutput.replacingOccurrences(of: "\n", with: "\r\n")
                + "\r\n\u{1b}[2m— Hết phiên trước —\u{1b}[0m\r\n")
        }

        let size = view.terminalDimensions
        let spec = TerminalSpec(
            id: id,
            metadata: metadata,
            executable: shell,
            // A leading dash makes it a login shell, so PATH matches Terminal.app.
            arguments: ["-\(shellName)"],
            environment: child,
            directory: directory,
            columns: size.cols,
            rows: size.rows
        )
        do {
            try TerminalConnection.shared.create(spec, for: self)
        } catch {
            failed(error.localizedDescription)
        }
    }

    /// Shows a shell that kept running while the app was closed.
    init(attachingTo info: TerminalInfo) {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let shellName = URL(fileURLWithPath: shell).lastPathComponent

        id = info.id
        number = info.metadata.number
        icon = info.metadata.icon
        color = info.metadata.color
        group = info.metadata.group
        taskName = info.metadata.taskName
        runItemID = info.metadata.runItemID
        self.shellName = shellName
        startDirectory = info.directory
        previousOutput = ""
        shellPid = info.pid
        view = Self.makeView()
        connect()
        // Its text is worth saving in case the computer restarts.
        view.markUsed()
        // Replayed at the size it was printed for, or lines wrap wrongly.
        if let columns = info.columns, let rows = info.rows {
            view.resize(cols: columns, rows: rows)
        }
        TerminalConnection.shared.attach(self)
        if taskName != nil { watchForIdle() }
    }

    private static func makeView() -> InputTrackingTerminalView {
        let view = InputTrackingTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = NSColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1)
        view.nativeForegroundColor = NSColor.white.withAlphaComponent(0.88)
        return view
    }

    private func connect() {
        let relay = TerminalViewRelay(id: id)
        self.relay = relay
        view.terminalDelegate = relay
        view.onInterrupt = { [weak self] in self?.interrupt() ?? false }
    }

    /// Read from `tasks.json` again for a shell found running: a terminal host
    /// older than these fields does not keep them, and the file may have changed.
    func show(_ appearance: TaskAppearance) {
        guard icon != appearance.icon || color != appearance.color || group != appearance.group else { return }
        icon = appearance.icon
        color = appearance.color
        group = appearance.group
    }

    /// Tasks can share dependencies by title. Editor files with the same
    /// basename must keep separate terminals, even within the same root.
    func matchesRun(_ itemID: String, title: String) -> Bool {
        guard let runItemID, taskName == title else { return false }
        if itemID.hasPrefix("file:") || runItemID.hasPrefix("file:") { return itemID == runItemID }
        return true
    }

    var title: String { customName ?? defaultTitle }

    /// A task keeps its name; a plain terminal takes the running program's.
    private var defaultTitle: String { taskName ?? program ?? shellName }

    /// An empty name goes back to the default one.
    func rename(_ name: String) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        customName = name.isEmpty || name == defaultTitle ? nil : name
    }

    /// Empties the screen and scrollback, and what the host would replay.
    func clear() {
        view.feed(text: "\u{1b}[H\u{1b}[2J\u{1b}[3J")
        TerminalConnection.shared.clear(id)
        // Asks an idle shell to draw its prompt again.
        if !isExited, !hasRunningCommand { view.send([12]) }
    }

    // MARK: - From the host

    func started(pid: pid_t) { shellPid = pid }

    func receive(_ data: Data, isReplay: Bool) {
        // Wait for Flutter itself, not a pre-launch task or device selection prompt.
        if flutterReady != nil && (flutterReady == false || !restartReady) {
            flutterOutput.append(data)
            if FlutterAction.reload.advertised(in: flutterOutput) { flutterReady = true }
            if FlutterAction.restart.advertised(in: flutterOutput) { restartReady = true }
            flutterOutput = flutterReady == true && restartReady ? Data() : Data(flutterOutput.suffix(16))
        }
        guard isReplay else { return view.feed(byteArray: [UInt8](data)[...]) }
        // Old output asks the terminal questions that were answered at the
        // time; answering again would type into the shell.
        relay?.isReplaying = true
        view.feed(byteArray: [UInt8](data)[...])
        DispatchQueue.main.async { [relay] in relay?.isReplaying = false }
    }

    func hasExited() { isExited = true }

    func failed(_ reason: String) {
        view.feed(text: "\r\nKhông mở được terminal: \(reason)\r\n")
        isExited = true
    }

    /// Types a command into a plain terminal.
    func type(_ command: String) {
        view.markUsed()
        view.send(txt: command + "\n")
    }

    /// Typed into the shell, which stays open once the command ends.
    func run(_ script: String) {
        view.send(txt: script + "\n")
        watchForIdle()
    }

    /// The shell takes a moment to start the command, so "nothing running" only
    /// counts once it has lasted, and longer while no command has been seen.
    private func watchForIdle() {
        idleWatch?.cancel()
        idleWatch = Task { [weak self] in
            var checks = 0
            var idleChecks = 0
            var hasRun = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                checks += 1
                let isRunning = hasRunningCommand
                hasRun = hasRun || isRunning
                idleChecks = isRunning ? 0 : idleChecks + 1
                // A command built into the shell never shows up as running.
                let isAwaiting = idleChecks >= 2 && (hasRun || checks >= 6)
                if isAwaiting != isAwaitingClose { isAwaitingClose = isAwaiting }
            }
        }
    }

    /// ⌃C in a task terminal: it only stops a running command, and closes the
    /// terminal once nothing is running. Returns true when it closed it.
    private func interrupt() -> Bool {
        guard taskName != nil else { return false }
        if hasRunningCommand {
            hasStoppedCommand = true
            return false
        }
        guard isAwaitingClose || hasStoppedCommand else { return false }
        onCloseRequested?()
        return true
    }

    var savedState: AppState.Terminal {
        let current = !isExited && shellPid > 1 ? ProcessWorkingDirectory.of(shellPid) : nil
        let text = String(decoding: view.getBufferAsData(kind: .normal, encoding: .utf8), as: UTF8.self)
        return AppState.Terminal(
            number: number,
            directory: current ?? startDirectory,
            // Without input there is only a new prompt, which would pile up on every launch.
            output: view.hasInput ? TerminalTranscript.trimmed(text) : previousOutput,
            title: taskName,
            name: customName
        )
    }

    var hasRunningCommand: Bool {
        !isExited && shellPid > 1 && ChildProcesses.exist(of: shellPid)
    }

    func refreshRunning() {
        let running = hasRunningCommand
        if running != isRunning { isRunning = running }
        let program = running && taskName == nil ? ForegroundProgram.name(ofShell: shellPid) : nil
        if program != self.program { self.program = program }
    }

    /// Ends the shell. Quitting the app does not.
    func close() {
        idleWatch?.cancel()
        TerminalConnection.shared.close(id)
    }
}

final class InputTrackingTerminalView: TerminalView {
    private(set) var hasInput = false
    var onInterrupt: (() -> Bool)?
    var menuActions: TerminalMenuActions?

    func markUsed() { hasInput = true }

    /// Told about each key before the terminal gets it, because SwiftTerm sends
    /// typed input straight to the process, past anything that can be overridden.
    /// Returns true when the key was used up and must not reach the terminal.
    func willType(_ event: NSEvent) -> Bool {
        hasInput = true
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == .control, event.charactersIgnoringModifiers?.lowercased() == "c" {
            // A held key must not close what it has just stopped.
            return !event.isARepeat && onInterrupt?() == true
        }
        return false
    }
}

/// Sends what the view produces to the shell.
@MainActor
private final class TerminalViewRelay: TerminalViewDelegate {
    private let id: UUID
    var isReplaying = false

    init(id: UUID) { self.id = id }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard !isReplaying else { return }
        TerminalConnection.shared.input(id, Data(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        TerminalConnection.shared.resize(id, columns: newCols, rows: newRows)
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        guard !isReplaying, let text = String(data: content, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// The terminals of one project.
struct ProjectTerminals {
    var sessions: [TerminalSession] = []
    var activeID: UUID?
    var isVisible = true
    var nextNumber = 1

    /// Sessions in the order they are listed: each group together.
    @MainActor var clusters: [[TerminalSession]] {
        TerminalGrouping.clusters(sessions) { $0.group }
    }

    var active: TerminalSession? {
        sessions.first { $0.id == activeID }
    }
}
