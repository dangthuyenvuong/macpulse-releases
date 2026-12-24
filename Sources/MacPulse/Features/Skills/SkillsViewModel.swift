import Foundation
import MacPulseCore
import Observation

enum ProviderSubSection: String, CaseIterable, Identifiable {
    case skills
    case config
    case projects

    var id: String { rawValue }

    var title: String {
        switch self {
        case .skills: "Skill"
        case .config: "Cấu hình"
        case .projects: "Dự án"
        }
    }

    var icon: String {
        switch self {
        case .skills: "doc.text"
        case .config: "gearshape"
        case .projects: "folder"
        }
    }
}

struct ConfigFileItem: Identifiable, Hashable {
    let id: String
    let title: String
    let url: URL
    let exists: Bool
}

@MainActor
@Observable
final class SkillsViewModel {
    struct ProviderChoice: Identifiable, Hashable, Sendable {
        let id: String
        let providerID: String
        let providerName: String
        let root: SkillRootDefinition
        let isDetected: Bool

        var kindLabel: String {
            root.kind == .shared ? "Dùng chung" : "Cá nhân"
        }
    }

    static let sharedProviderID = "agents"

    private enum DocumentOutcome: Sendable {
        case success(SkillDocument)
        case failure(String)
    }

    private enum CreateOutcome: Sendable {
        case success(URL)
        case failure(String)
    }

    private enum ConfigOutcome: Sendable {
        case success(ConfigDocument)
        case failure(String)
    }

    private static let genericConfigNames = [
        "config.json", "config.jsonc", "config.toml", "config.yaml", "config.yml",
        "settings.json", "settings.local.json", "mcp.json", "mcp_config.json",
        "argv.json", "opencode.json", "opencode.jsonc",
    ]

    // MARK: - Catalog

    private(set) var groups: [SkillProviderGroup] = []
    private(set) var unreadablePaths: [String] = []
    private(set) var isLoading = false

    // MARK: - Navigation

    private(set) var selectedProviderID: String?
    private(set) var extraProviderIDs: Set<String> = []
    var subSection: ProviderSubSection = .skills
    var searchText = ""

    // MARK: - Skill

    private(set) var selectedSkillID: Skill.ID?
    private(set) var selectedSkill: Skill?
    private(set) var document: SkillDocument?
    private(set) var blocks: [MarkdownBlock] = []
    private(set) var isLoadingDocument = false
    private(set) var documentError: String?

    private(set) var isEditing = false
    var editorText = ""
    private(set) var savedText = ""
    private(set) var isSaving = false
    private(set) var saveError: String?

    // MARK: - Config

    private(set) var configFiles: [ConfigFileItem] = []
    private(set) var selectedConfigID: String?
    private(set) var configDocument: ConfigDocument?
    private(set) var configError: String?
    private(set) var isLoadingConfig = false

    // MARK: - Projects

    private(set) var projects: [ProjectEntry] = []
    private(set) var isLoadingProjects = false
    private(set) var projectsLoaded = false
    private(set) var projectError: String?
    private(set) var selectedProject: ProjectEntry?
    private var projectCache: [String: [ProjectEntry]] = [:]

    // MARK: - Create

    private(set) var isCreating = false
    private(set) var createError: String?

    // MARK: - Restore

    private var isRestored = false
    private var pendingDraft: (text: String, base: String)?
    private var pendingProjectPath: String?

    /// Nil until the previous state is applied, so defaults never overwrite it.
    var savedState: AppState.Skills? {
        guard isRestored else { return nil }
        var state = AppState.Skills()
        state.providerID = selectedProviderID
        state.extraProviderIDs = extraProviderIDs
        state.section = subSection.rawValue
        state.search = searchText
        state.skillID = selectedSkillID
        state.configID = selectedConfigID
        state.projectPath = selectedProject?.path ?? pendingProjectPath
        state.draft = pendingDraft?.text ?? (isDirty ? editorText : nil)
        state.draftBase = pendingDraft?.base ?? (isDirty ? savedText : nil)
        return state
    }

    func restore(_ saved: AppState.Skills?) {
        guard !isRestored else { return }
        defer { isRestored = true }
        guard let saved, let providerID = saved.providerID,
              groups.contains(where: { $0.id == providerID })
        else { return }

        extraProviderIDs = saved.extraProviderIDs
        selectProvider(providerID)
        pendingProjectPath = saved.projectPath
        selectSection(saved.section.flatMap(ProviderSubSection.init) ?? .skills)
        applyPendingProject()
        searchText = saved.search

        if let configID = saved.configID, configFiles.contains(where: { $0.id == configID }) {
            selectedConfigID = configID
            if subSection == .config { loadSelectedConfig() }
        }

        if subSection == .skills,
           let skill = selectedProvider?.skills.first(where: { $0.id == saved.skillID }) {
            if let draft = saved.draft, let base = saved.draftBase {
                pendingDraft = (draft, base)
            }
            openSkill(skill)
        }
    }

    private func applyPendingDraft() {
        guard let draft = pendingDraft else { return }
        pendingDraft = nil
        beginEditing()
        guard isEditing else { return }
        editorText = draft.text
        if savedText != draft.base {
            saveError = "File đã thay đổi sau khi bạn soạn bản nháp này. Lưu sẽ ghi đè nội dung mới."
        }
    }

    private func applyPendingProject() {
        guard projectsLoaded, let path = pendingProjectPath else { return }
        pendingProjectPath = nil
        selectedProject = projects.first { $0.path == path }
    }

    let providerChoices: [ProviderChoice]
    private let providerBaseDirectories: [String: URL]

    init() {
        let editableRoots = SkillProviderRegistry.editableRoots()

        providerChoices = editableRoots
            .map { entry in
                ProviderChoice(
                    id: entry.root.url.standardizedFileURL.path,
                    providerID: entry.provider.id,
                    providerName: entry.provider.name,
                    root: entry.root,
                    isDetected: FileManager.default.fileExists(atPath: entry.root.url.path)
                )
            }
            .sorted { lhs, rhs in
                if lhs.isDetected != rhs.isDetected { return lhs.isDetected }
                if lhs.providerName != rhs.providerName {
                    return lhs.providerName.localizedCaseInsensitiveCompare(rhs.providerName) == .orderedAscending
                }
                return lhs.id < rhs.id
            }

        var bases: [String: URL] = [:]
        for entry in editableRoots where bases[entry.provider.id] == nil {
            bases[entry.provider.id] = entry.root.url.deletingLastPathComponent()
        }
        providerBaseDirectories = bases
    }

    // MARK: - Derived catalog

    var selectedProvider: SkillProviderGroup? {
        groups.first { $0.id == selectedProviderID }
    }

    var tabProviders: [SkillProviderGroup] {
        let shared = groups.filter { $0.id == Self.sharedProviderID }
        let detected = groups
            .filter {
                $0.id != Self.sharedProviderID
                    && ($0.isDetected || extraProviderIDs.contains($0.id))
            }
            .sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        return shared + detected
    }

    var undetectedProviders: [SkillProviderGroup] {
        groups
            .filter {
                $0.id != Self.sharedProviderID
                    && !$0.isDetected
                    && !extraProviderIDs.contains($0.id)
            }
            .sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    var totalSkillCount: Int {
        groups.reduce(0) { $0 + $1.skills.count }
    }

    var detectedProviderCount: Int {
        groups.filter { $0.isDetected && !$0.skills.isEmpty }.count
    }

    var filteredSkills: [Skill] {
        guard let provider = selectedProvider else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return provider.skills }

        return provider.skills.filter { skill in
            skill.name.lowercased().contains(query)
                || (skill.summary?.lowercased().contains(query) ?? false)
                || skill.directory.path.lowercased().contains(query)
        }
    }

    var isDirty: Bool { isEditing && editorText != savedText }

    var canEdit: Bool {
        guard let selectedSkill else { return false }
        return !selectedSkill.isReadOnly
    }

    var defaultCreateRootID: String {
        if let selectedSkill,
           let match = providerChoices.first(where: {
               $0.root.url.standardizedFileURL.path
                   == selectedSkill.rootURL.standardizedFileURL.path
           }) {
            return match.id
        }
        if let selectedProvider,
           let match = providerChoices.first(where: { $0.providerID == selectedProvider.id }) {
            return match.id
        }
        if let firstGroup = groups.first(where: { $0.isDetected }) {
            if let match = providerChoices.first(where: { $0.providerID == firstGroup.id }) {
                return match.id
            }
        }
        return providerChoices.first?.id ?? ""
    }

    // MARK: - Loading

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let catalog = await Task.detached(priority: .userInitiated) {
            SkillDiscovery.scan()
        }.value

        groups = catalog.groups
        unreadablePaths = catalog.unreadablePaths

        if let selectedProviderID, groups.contains(where: { $0.id == selectedProviderID }) {
            refreshConfigFiles()

            if let selectedSkillID {
                if let match = groups.flatMap(\.skills).first(where: { $0.id == selectedSkillID }) {
                    selectedSkill = match
                } else {
                    closeSkill()
                }
            }
            return
        }

        if let first = tabProviders.first {
            selectProvider(first.id)
        }
    }

    func selectProvider(_ id: String) {
        guard groups.contains(where: { $0.id == id }) else { return }

        if !tabProviders.contains(where: { $0.id == id }) {
            extraProviderIDs.insert(id)
        }

        selectedProviderID = id
        searchText = ""
        closeSkill()
        selectedProject = nil
        pendingProjectPath = nil
        projects = []
        projectsLoaded = false
        projectError = nil
        configDocument = nil
        configError = nil
        selectedConfigID = nil
        configFiles = []
        refreshConfigFiles()

        if subSection == .config {
            loadSelectedConfig()
        } else if subSection == .projects {
            loadProjectsIfNeeded()
        }
    }

    func selectSection(_ section: ProviderSubSection) {
        subSection = section
        if section != .skills {
            closeSkill()
        }

        switch section {
        case .skills:
            break
        case .config:
            refreshConfigFiles()
            loadSelectedConfig()
        case .projects:
            loadProjectsIfNeeded()
        }
    }

    // MARK: - Skill selection

    func openSkill(_ skill: Skill) {
        if selectedSkillID == skill.id { return }

        if selectedSkillID != nil { pendingDraft = nil }
        selectedSkillID = skill.id
        selectedSkill = skill
        isEditing = false
        editorText = ""
        savedText = ""
        saveError = nil
        document = nil
        blocks = []
        documentError = nil
        loadDocument(for: skill)
    }

    func closeSkill() {
        pendingDraft = nil
        selectedSkillID = nil
        selectedSkill = nil
        document = nil
        blocks = []
        documentError = nil
        isLoadingDocument = false
        isEditing = false
        editorText = ""
        savedText = ""
        saveError = nil
    }

    func reloadDocument() {
        guard let selectedSkill else { return }
        loadDocument(for: selectedSkill)
    }

    private func loadDocument(for skill: Skill) {
        isLoadingDocument = true
        let url = skill.skillFile
        let id = skill.id

        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> DocumentOutcome in
                do {
                    return .success(try SkillDocumentLoader.load(at: url))
                } catch {
                    return .failure(error.localizedDescription)
                }
            }.value

            guard let self, self.selectedSkillID == id else { return }
            self.isLoadingDocument = false

            switch outcome {
            case .success(let document):
                self.document = document
                self.blocks = MarkdownBlockParser.parse(document.body)
                self.editorText = document.raw
                self.savedText = document.raw
                self.applyPendingDraft()
            case .failure(let message):
                self.documentError = message
            }
        }
    }

    // MARK: - Editing

    func beginEditing() {
        guard let document, canEdit else { return }
        isEditing = true
        editorText = document.raw
        savedText = document.raw
        saveError = nil
    }

    func cancelEditing() {
        isEditing = false
        editorText = savedText
        saveError = nil
    }

    @discardableResult
    func save() async -> Bool {
        guard let skill = selectedSkill, isEditing, !skill.isReadOnly else { return false }

        let text = editorText
        let url = skill.skillFile
        isSaving = true
        defer { isSaving = false }

        let failure: String? = await Task.detached(priority: .userInitiated) {
            do {
                try SkillStore().save(text: text, to: url)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value

        if let failure {
            saveError = "Không lưu được: \(failure)"
            return false
        }

        savedText = text
        let parsed = SkillDocument.parse(text)
        document = parsed
        blocks = MarkdownBlockParser.parse(parsed.body)
        isEditing = false
        saveError = nil
        return true
    }

    // MARK: - Config

    func refreshConfigFiles() {
        guard let provider = selectedProvider else {
            configFiles = []
            selectedConfigID = nil
            return
        }

        var items: [ConfigFileItem] = []
        var seen = Set<String>()

        for file in provider.configFiles {
            let path = file.url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            items.append(
                ConfigFileItem(
                    id: path,
                    title: file.title,
                    url: file.url,
                    exists: FileManager.default.fileExists(atPath: path)
                )
            )
        }

        if let base = providerBaseDirectories[provider.id] {
            for name in Self.genericConfigNames {
                let url = base.appendingPathComponent(name)
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted,
                      FileManager.default.fileExists(atPath: path)
                else { continue }
                items.append(ConfigFileItem(id: path, title: name, url: url, exists: true))
            }
        }

        configFiles = items

        if selectedConfigID == nil || !items.contains(where: { $0.id == selectedConfigID }) {
            selectedConfigID = items.first(where: { $0.exists })?.id ?? items.first?.id
        }
    }

    func selectConfigFile(_ item: ConfigFileItem) {
        selectedConfigID = item.id
        loadSelectedConfig()
    }

    func loadSelectedConfig() {
        guard let item = configFiles.first(where: { $0.id == selectedConfigID }) else {
            configDocument = nil
            configError = nil
            return
        }

        guard item.exists else {
            configDocument = nil
            configError = nil
            isLoadingConfig = false
            return
        }

        isLoadingConfig = true
        configError = nil
        let url = item.url

        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) { () -> ConfigOutcome in
                do {
                    return .success(try ProviderConfigLoader.load(at: url))
                } catch ProviderConfigLoader.LoadError.binaryFile {
                    return .failure("Tệp nhị phân nên không hiển thị được.")
                } catch {
                    return .failure(error.localizedDescription)
                }
            }.value

            guard let self, self.selectedConfigID == item.id else { return }
            self.isLoadingConfig = false

            switch outcome {
            case .success(let document):
                self.configDocument = document
                self.configError = nil
            case .failure(let message):
                self.configDocument = nil
                self.configError = message
            }
        }
    }

    // MARK: - Projects

    func loadProjectsIfNeeded(force: Bool = false) {
        guard let provider = selectedProvider else { return }
        if !force, projectsLoaded { return }

        if !force, let cached = projectCache[provider.id] {
            projects = cached
            projectsLoaded = true
            applyPendingProject()
            return
        }

        isLoadingProjects = true
        projectError = nil
        let sources = provider.projectSources

        Task { [weak self] in
            let entries = await Task.detached(priority: .utility) {
                ProjectDiscovery.scan(sources: sources)
            }.value

            guard let self, self.selectedProviderID == provider.id else { return }
            self.projects = entries
            self.projectCache[provider.id] = entries
            self.projectsLoaded = true
            self.isLoadingProjects = false
            self.applyPendingProject()
        }
    }

    func selectProject(_ project: ProjectEntry) {
        selectedProject = project
    }

    func closeProject() {
        selectedProject = nil
    }

    // MARK: - Create / delete

    func clearCreateError() {
        createError = nil
    }

    @discardableResult
    func create(rootID: String, name: String, description: String, body: String) async -> Bool {
        guard let choice = providerChoices.first(where: { $0.id == rootID }) else {
            createError = "Chưa chọn nơi lưu skill."
            return false
        }

        isCreating = true
        createError = nil
        defer { isCreating = false }

        let root = choice.root.url
        let outcome: CreateOutcome = await Task.detached(priority: .userInitiated) {
            do {
                let url = try SkillStore().create(
                    in: root,
                    name: name,
                    description: description,
                    body: body
                )
                return .success(url)
            } catch {
                return .failure(error.localizedDescription)
            }
        }.value

        switch outcome {
        case .success(let directory):
            await load()
            if let skill = groups.flatMap(\.skills).first(where: {
                $0.directory.standardizedFileURL.path == directory.standardizedFileURL.path
            }) {
                openSkill(skill)
            }
            return true
        case .failure(let message):
            createError = "Không tạo được skill: \(message)"
            return false
        }
    }

    func delete(_ skill: Skill) async -> SkillStore.DeleteOutcome {
        let outcome = await Task.detached(priority: .userInitiated) {
            SkillStore().delete(skill)
        }.value

        switch outcome {
        case .trashed, .removedLink:
            if selectedSkillID == skill.id {
                closeSkill()
            }
            await load()
        case .blocked, .failed:
            break
        }

        return outcome
    }
}
