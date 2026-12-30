import Foundation
import MacPulseCore
import Observation

/// Keeps the task skill installed for Claude Code and Codex, unless the user
/// turned it off in the app menu.
@MainActor @Observable
final class TaskSkillSetting {
    static let shared = TaskSkillSetting()

    private let skill: TaskSkill?
    private(set) var isOn: Bool

    private init() {
        let skill = Self.makeSkill()
        self.skill = skill
        isOn = skill?.isEnabled ?? false
    }

    func start() {
        try? skill?.sync()
    }

    func set(_ on: Bool) {
        try? skill?.setEnabled(on)
        isOn = skill?.isEnabled ?? false
    }

    private static func makeSkill() -> TaskSkill? {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let home = environment["MACPULSE_SKILL_HOME"] { return TaskSkill(home: URL(fileURLWithPath: home)) }
        // A test run must not write into the real home folder.
        if environment["MACPULSE_STATE_FILE"] != nil || environment["MACPULSE_PROJECTS_FILE"] != nil
            || environment["MACPULSE_SNAPSHOT_PATH"] != nil { return nil }
        #endif
        return TaskSkill()
    }
}
