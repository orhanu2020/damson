import Foundation
import Hummingbird
import DamsonTools
import DamsonCore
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
    public var projects: [Project]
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
        StateDTO(projects: projects,
                 projectLogs: projectLog.mapValues { Array($0.suffix(200)) },
                 running: projects.filter { isRunning($0.id) }.map { $0.id },
                 company: company, personStatus: personStatus, personChats: personChats,
                 personResponding: Array(personResponding), approvals: approvals, settings: settings,
                 skills: skills.map { SkillDTO(id: $0.id, name: $0.name, description: $0.description, plugin: $0.plugin) },
                 notice: notice, mcpLog: mcpLog, ollamaModels: ollamaModels)
    }
}
