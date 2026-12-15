import Foundation
import Hummingbird
import DamsonTools
import DamsonCore
import DamsonProviders
import DamsonService

/// A skill as the browser sees it.
public struct SkillDTO: Codable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var plugin: String?
}

/// Everything the browser needs on load; later changes arrive as events.
public struct StateDTO: Encodable, Sendable {
    public var projects: [ProjectView]
    public var projectLogs: [String: [String]]
    public var running: [String]
    public var company: CompanyView
    public var personStatus: [String: PersonStatus]
    public var personChats: [String: [ChatMessage]]
    public var personResponding: [String]
    public var approvals: [ApprovalRequest]
    public var settings: DamsonSettings
    public var skills: [SkillDTO]
    public var notice: String
    public var mcpLog: [String]
    public var ollamaModels: [String]
}

struct ErrorDTO: Codable { var error: String }

enum JSON {
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    static func response<T: Encodable>(_ value: T, status: HTTPResponse.Status = .ok) throws -> Response {
        let data = try encoder().encode(value)
        return Response(status: status, headers: [.contentType: "application/json; charset=utf-8"],
                        body: .init(byteBuffer: ByteBuffer(bytes: data)))
    }

    static func error(_ message: String, status: HTTPResponse.Status) -> Response {
        (try? response(ErrorDTO(error: message), status: status)) ?? Response(status: status)
    }
}

extension DamsonService {
    func stateDTO() -> StateDTO {
        StateDTO(projects: projects.map(view),
                 projectLogs: projectLog.mapValues { Array($0.suffix(200)) },
                 running: projects.filter { isRunning($0.id) }.map { $0.id },
                 company: companyView(), personStatus: personStatus, personChats: personChats,
                 personResponding: Array(personResponding), approvals: approvals, settings: settings,
                 skills: skills.map { SkillDTO(id: $0.id, name: $0.name, description: $0.description, plugin: $0.plugin) },
                 notice: notice, mcpLog: mcpLog, ollamaModels: ollamaModels)
    }
}

// MARK: Project views (what the browser shows, so it never re-implements titles, files or roles)

public struct StepInfo: Encodable, Sendable {
    public var title: String
    public var outputFile: String?
    public var role: String?
    public var roleTitle: String?
    public var canFail: Bool
    /// Who does the step, in order (person ids).
    public var crew: [String]
    /// Why a waiting gate should not simply be approved.
    public var gateWarning: String?
    /// For a gate: the report the user should read before deciding.
    public var report: String?
}

/// A project as the browser sees it: every `Project` field, plus what the app works out from it.
public struct ProjectView: Encodable, Sendable {
    public var project: Project
    public var running: Bool
    public var finished: Bool
    public var examples: [String]
    public var links: [String]
    public var missingRoles: [String]
    public var stepInfo: [String: StepInfo]
    /// Step ids in the order the process runs them (for lists).
    public var order: [String]
    /// A one-line description of each environment's target, by name.
    public var environmentSummaries: [String: String]
    /// Task ids per board column (keys are BoardColumn raw values), the open sprint's number and the active step ids.
    public var board: [String: [String]] = [:]
    public var sprint: Int?
    public var activeSteps: [String] = []
    /// How many tasks the next sprint takes.
    public var nextSprintSize: Int = 0

    enum Extra: String, CodingKey { case running, finished, examples, links, missingRoles, stepInfo, order, environmentSummaries, board, sprint, activeSteps, nextSprintSize }

    public func encode(to encoder: Encoder) throws {
        try project.encode(to: encoder)
        var c = encoder.container(keyedBy: Extra.self)
        try c.encode(running, forKey: .running)
        try c.encode(finished, forKey: .finished)
        try c.encode(examples, forKey: .examples)
        try c.encode(links, forKey: .links)
        try c.encode(missingRoles, forKey: .missingRoles)
        try c.encode(stepInfo, forKey: .stepInfo)
        try c.encode(order, forKey: .order)
        try c.encode(environmentSummaries, forKey: .environmentSummaries)
        try c.encode(board, forKey: .board)
        try c.encode(sprint, forKey: .sprint)
        try c.encode(activeSteps, forKey: .activeSteps)
        try c.encode(nextSprintSize, forKey: .nextSprintSize)
    }
}

extension DamsonService {
    func view(_ p: Project) -> ProjectView {
        var info: [String: StepInfo] = [:]
        for (i, s) in p.steps.enumerated() {
            info[s.id] = StepInfo(title: s.title, outputFile: s.outputFile, role: s.role?.rawValue, roleTitle: s.role?.title,
                                  canFail: s.kind.branches, crew: stepCrew(p, s).map { $0.id },
                                  gateWarning: s.kind == .approval ? gateWarning(p, index: i) : nil,
                                  report: s.kind == .approval ? p.reportBefore(i) : nil)
        }
        return ProjectView(project: p, running: isRunning(p.id), finished: p.isFinished,
                           examples: ProjectFlow.exampleFiles(in: p).filter { Self.isPicture($0, in: p) },
                           links: ProjectFlow.exampleLinks(in: p),
                           missingRoles: missingTeams(for: p).map { $0.rawValue }, stepInfo: info,
                           order: p.orderedSteps.map { $0.id },
                           environmentSummaries: Dictionary(p.environments.map { ($0.name, $0.summary) }, uniquingKeysWith: { a, _ in a }),
                           board: Dictionary(uniqueKeysWithValues: p.board.map { ($0.key.rawValue, $0.value) }),
                           sprint: p.currentSprint?.number, activeSteps: p.activeSteps.map { $0.id }, nextSprintSize: p.nextSprintSize)
    }

    func view(id: String) -> ProjectView? { projects.first { $0.id == id }.map(view) }

    /// Example pictures only: agents may leave other files or folders in handoff/examples.
    static func isPicture(_ path: String, in p: Project) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        guard ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "tiff"].contains(ext) else { return false }
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: p.folderURL.appendingPathComponent(path).path, isDirectory: &dir) && !dir.boolValue
    }
}

// MARK: Meta: the fixed lists the browser needs

struct MetaDTO: Encodable {
    struct Kind: Encodable { var kind: String; var title: String; var role: String?; var canFail: Bool }
    struct Named: Encodable { var id: String; var title: String }
    struct Option: Encodable { var key: String; var label: String; var placeholder: String }
    struct Target: Encodable { var id: String; var title: String; var options: [Option] }
    struct Mode: Encodable { var id: String; var title: String; var summary: String; var detail: String }
    struct Tool: Encodable { var name: String; var description: String }
    var stepKinds: [Kind]
    var roles: [Named]
    var deployTargets: [Target]
    var modes: [Mode]
    var edgeConditions: [Named]
    var tools: [Tool]
    var claudeModels: [String]
    var agentRoles: [Named]
}

extension DamsonService {
    func metaDTO() -> MetaDTO {
        MetaDTO(
            stepKinds: StepKind.allCases.map { k in
                .init(kind: k.rawValue, title: k.label, role: k.role?.rawValue, canFail: k.branches)
            },
            roles: TeamRole.allCases.map { .init(id: $0.rawValue, title: $0.title) },
            deployTargets: DeployTarget.allCases.map { t in
                .init(id: t.rawValue, title: t.title, options: t.options.map { .init(key: $0.key, label: $0.label, placeholder: $0.placeholder) })
            },
            modes: ProjectMode.allCases.map { .init(id: $0.rawValue, title: $0.title, summary: $0.summary, detail: $0.detail) },
            edgeConditions: EdgeCondition.allCases.map { .init(id: $0.rawValue, title: $0.label) },
            tools: engine.tools.specs.map { .init(name: $0.name, description: $0.description) },
            claudeModels: ClaudeCodeProvider.knownModels,
            agentRoles: AgentRole.allCases.map { .init(id: $0.rawValue, title: $0.displayName) })
    }
}

/// The company as the browser sees it: teams and people, plus each person's capability group (as on the Agents page).
public struct CompanyView: Encodable, Sendable {
    public var company: Company
    public var capabilities: [String: String]
    /// The team new agents join (the first with room).
    public var homeTeamID: String?

    enum Extra: String, CodingKey { case capabilities, homeTeamID }

    public func encode(to encoder: Encoder) throws {
        try company.encode(to: encoder)
        var c = encoder.container(keyedBy: Extra.self)
        try c.encode(capabilities, forKey: .capabilities)
        try c.encodeIfPresent(homeTeamID, forKey: .homeTeamID)
    }
}

extension DamsonService {
    func companyView() -> CompanyView {
        CompanyView(company: company,
                    capabilities: Dictionary(company.allPeople.map { ($0.id, ProjectFlow.capability(of: $0, in: company)) }, uniquingKeysWith: { a, _ in a }),
                    homeTeamID: company.teams.first(where: { $0.members.count < Company.maxMembers })?.id)
    }
}
