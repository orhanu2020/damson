import Foundation
import Combine
import DamsonSupport
import DamsonProviders
import DamsonStore
import DamsonTools
import DamsonCore
import DamsonTools

/// Damson's app model without any user interface: company, projects and their runs, agent chats,
/// approvals and settings. Front ends (the SwiftUI app, the web server) read its state and listen to `subscribe()`.
@MainActor
public final class DamsonService: ObservableObject {
    public let engine: DamsonEngine
    public let events = EventHub()
    let projectsFile: URL
    let companyFile: URL
    let teamAgent: TeamAgent

    @Published public var company: Company {
        didSet {
            guard company != oldValue else { return }
            company.save(to: companyFile)
            events.publish(.companyUpdated(company))
        }
    }
    /// The user's Claude skills (~/.claude/skills) and installed plugins' skills, read-only.
    @Published public internal(set) var skills: [SkillInfo] = []
    @Published public internal(set) var personStatus: [String: PersonStatus] = [:] {
        didSet {
            for id in Set(oldValue.keys).union(personStatus.keys) where oldValue[id] != personStatus[id] {
                events.publish(.personStatus(personID: id, status: personStatus[id]))
            }
        }
    }
    @Published public internal(set) var projects: [Project] {
        didSet {
            guard !reloadingProjects else { return }
            ProjectStore.save(projects, to: projectsFile)
            projectsStamp = ProjectStore.modificationDate(of: projectsFile)
        }
    }
    @Published public internal(set) var projectLog: [String: [String]] = [:]
    /// Direct chats with people, by person id.
    @Published public internal(set) var personChats: [String: [ChatMessage]] = [:]
    @Published public internal(set) var personResponding: Set<String> = []
    /// Called with each sentence an agent replies (the SwiftUI app speaks them while it still has voice).
    public var onReplySentence: (@Sendable (String) -> Void)?
    /// Change them with `updateSettings`, which saves them and tells the engine.
    @Published public internal(set) var settings: DamsonSettings
    /// Tool approvals waiting for the user, oldest first.
    @Published public internal(set) var approvals: [ApprovalRequest] = []
    @Published public var notice: String = ""
    @Published public internal(set) var mcpLog: [String] = []
    @Published public internal(set) var ollamaModels: [String] = []
    @Published public internal(set) var localPresetMessage: String = ""
    let saveSettings: (DamsonSettings) -> Void
    var started = false
    var background: [Task<Void, Never>] = []

    var projectTasks: [String: Task<Void, Never>] = [:]
    var reloadingProjects = false
    var projectsStamp: Date?

    public init(engine: DamsonEngine, settings: DamsonSettings, projectsFile: URL? = nil, companyFile: URL? = nil,
                teamAgent: TeamAgent = LangGraphTeamAgent(), saveSettings: @escaping (DamsonSettings) -> Void = { $0.save() }) {
        self.saveSettings = saveSettings
        self.engine = engine
        self.settings = settings
        self.teamAgent = teamAgent
        self.projectsFile = projectsFile ?? ProjectStore.fileURL
        self.companyFile = companyFile ?? Company.fileURL
        self.company = Company.load(from: self.companyFile) ?? .sample
        self.projects = ProjectStore.load(from: self.projectsFile)
        self.projectsStamp = ProjectStore.modificationDate(of: self.projectsFile)
        reloadSkills()
        // Drop assigned skills that do not exist among the user's Claude skills (e.g. from older versions).
        if !skills.isEmpty {
            let known = Set(skills.map { $0.id })
            for t in company.teams.indices { for m in company.teams[t].members.indices {
                company.teams[t].members[m].skills.removeAll { !known.contains($0) }
            } }
        }
    }

    public func subscribe() -> AsyncStream<ServiceEvent> { events.subscribe() }

    /// Picks up changes another process made to projects.json (for example a headless run), unless this app is running a project itself.
    public func syncProjectsFromDisk() {
        guard projectTasks.isEmpty, let stamp = ProjectStore.modificationDate(of: projectsFile), stamp != projectsStamp else { return }
        projectsStamp = stamp
        let loaded = ProjectStore.load(from: projectsFile)
        guard loaded != projects else { return }
        let old = projects
        reloadingProjects = true
        projects = loaded
        reloadingProjects = false
        for p in loaded where !old.contains(p) { events.publish(.projectUpdated(p)) }
        for p in old where !loaded.contains(where: { $0.id == p.id }) { events.publish(.projectRemoved(id: p.id)) }
    }

    // MARK: Company basics the process needs

    func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    public func addTeam(name: String) {
        guard company.teams.count < Company.maxTeams else { return }
        company.teams.append(Team(id: newID(), name: name, members: []))
    }

    public func reloadSkills() { skills = SkillStore.list() }
}
