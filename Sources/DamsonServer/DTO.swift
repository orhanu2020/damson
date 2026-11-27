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
    public var company: Company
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
                 company: company, personStatus: personStatus, personChats: personChats,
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

    enum Extra: String, CodingKey { case running, finished, examples, links, missingRoles, stepInfo }

    public func encode(to encoder: Encoder) throws {
        try project.encode(to: encoder)
        var c = encoder.container(keyedBy: Extra.self)
        try c.encode(running, forKey: .running)
        try c.encode(finished, forKey: .finished)
        try c.encode(examples, forKey: .examples)
        try c.encode(links, forKey: .links)
        try c.encode(missingRoles, forKey: .missingRoles)
        try c.encode(stepInfo, forKey: .stepInfo)
    }
}

extension DamsonService {
    func view(_ p: Project) -> ProjectView {
        var info: [String: StepInfo] = [:]
        for (i, s) in p.steps.enumerated() {
            info[s.id] = StepInfo(title: s.title, outputFile: s.outputFile, role: s.role?.rawValue, roleTitle: s.role?.title,
                                  canFail: s.kind.branches, crew: stepCrew(p, s).map { $0.id },
                                  gateWarning: s.kind == .approval ? gateWarning(p, index: i) : nil)
        }
        return ProjectView(project: p, running: isRunning(p.id), finished: p.isFinished,
                           examples: ProjectFlow.exampleFiles(in: p).filter { $0 != ProjectFlow.linksFile },
                           links: ProjectFlow.exampleLinks(in: p),
                           missingRoles: missingTeams(for: p).map { $0.rawValue }, stepInfo: info)
    }

    func view(id: String) -> ProjectView? { projects.first { $0.id == id }.map(view) }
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
