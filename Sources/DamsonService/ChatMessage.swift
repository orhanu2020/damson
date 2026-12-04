import Foundation

/// One line in a chat with an agent.
public struct ChatMessage: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case user, assistant, system, tool }
    public var id: String
    public var kind: Kind
    public var text: String
    public var date: Date
    /// Pictures attached to the message (PNG data). Encoded as base64 strings.
    public var images: [Data]

    public init(id: String = UUID().uuidString, kind: Kind, text: String, date: Date = Date(),
                images: [Data] = []) {
        self.id = id; self.kind = kind; self.text = text; self.date = date
        self.images = images
    }
}

/// What an agent is doing right now, shown on the office floor.
public enum PersonStatus: Equatable, Codable, Sendable {
    case working
    case replied(String)
}
