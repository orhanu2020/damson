import Foundation
import DamsonSupport
import DamsonTools
import DamsonCore

/// A change in the service that front ends (the SwiftUI app, browser tabs) show.
/// Encoded as `{"type": "<dotted.name>", "payload": {...}}`.
public enum ServiceEvent: Encodable, Sendable {
    case projectUpdated(Project)
    case projectRemoved(id: String)
    case projectLog(projectID: String, line: String)
    case personStatus(personID: String, status: PersonStatus?)
    /// Insert or replace the message with this id in the person's chat.
    case chatMessage(personID: String, message: ChatMessage)
    case chatCleared(personID: String)
    case companyUpdated(Company)
    case approvalRequested(ApprovalRequest)
    case approvalResolved(id: String)
    case settingsUpdated(DamsonSettings)
    case notice(String)

    public var type: String {
        switch self {
        case .projectUpdated: return "project.updated"
        case .projectRemoved: return "project.removed"
        case .projectLog: return "project.log"
        case .personStatus: return "person.status"
        case .chatMessage: return "chat.message"
        case .chatCleared: return "chat.cleared"
        case .companyUpdated: return "company.updated"
        case .approvalRequested: return "approval.requested"
        case .approvalResolved: return "approval.resolved"
        case .settingsUpdated: return "settings.updated"
        case .notice: return "notice"
        }
    }

    private enum Key: String, CodingKey { case type, payload }
    private struct Fields: Encodable {
        var values: [String: AnyEncodable]
        func encode(to encoder: Encoder) throws { try values.encode(to: encoder) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(type, forKey: .type)
        switch self {
        case .projectUpdated(let p): try c.encode(p, forKey: .payload)
        case .projectRemoved(let id): try c.encode(["id": id], forKey: .payload)
        case .projectLog(let pid, let line): try c.encode(["projectID": pid, "line": line], forKey: .payload)
        case .personStatus(let id, let status):
            try c.encode(Fields(values: ["personID": AnyEncodable(id), "status": AnyEncodable(status)]), forKey: .payload)
        case .chatMessage(let id, let m):
            try c.encode(Fields(values: ["personID": AnyEncodable(id), "message": AnyEncodable(m)]), forKey: .payload)
        case .chatCleared(let id): try c.encode(["personID": id], forKey: .payload)
        case .companyUpdated(let company): try c.encode(company, forKey: .payload)
        case .approvalRequested(let a): try c.encode(a, forKey: .payload)
        case .approvalResolved(let id): try c.encode(["id": id], forKey: .payload)
        case .settingsUpdated(let s): try c.encode(s, forKey: .payload)
        case .notice(let text): try c.encode(["text": text], forKey: .payload)
        }
    }
}

struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void
    init<T: Encodable>(_ value: T) { encodeValue = value.encode }
    func encode(to encoder: Encoder) throws { try encodeValue(encoder) }
}

/// Sends service events to any number of subscribers. A slow or gone subscriber never blocks the service:
/// each keeps at most the newest 500 events.
public final class EventHub: @unchecked Sendable {
    private let subscribers = Locked<[UUID: AsyncStream<ServiceEvent>.Continuation]>([:])

    public init() {}

    public func subscribe() -> AsyncStream<ServiceEvent> {
        AsyncStream<ServiceEvent>(bufferingPolicy: .bufferingNewest(500)) { continuation in
            let id = UUID()
            self.subscribers.withLock { $0[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.subscribers.withLock { _ = $0.removeValue(forKey: id) }
            }
        }
    }

    public func publish(_ event: ServiceEvent) {
        for continuation in subscribers.current.values { continuation.yield(event) }
    }

    var subscriberCount: Int { subscribers.current.count }
}
