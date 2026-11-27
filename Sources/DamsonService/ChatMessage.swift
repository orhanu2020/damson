import Foundation

/// One line in a chat with an agent.
public struct ChatMessage: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case user, assistant, system, tool }
    public var id: String
    public var kind: Kind
    public var text: String
    public var date: Date
    public var viaVoice: Bool
    /// Pictures attached to the message (PNG data). Encoded as base64 strings.
    public var images: [Data]
    /// True while the user is still speaking and the text is a live, unfinished transcript.
    public var isLive: Bool

    public init(id: String = UUID().uuidString, kind: Kind, text: String, date: Date = Date(),
                viaVoice: Bool = false, images: [Data] = [], isLive: Bool = false) {
        self.id = id; self.kind = kind; self.text = text; self.date = date
        self.viaVoice = viaVoice; self.images = images; self.isLive = isLive
    }
}

/// What an agent is doing right now, shown on the office floor.
public enum PersonStatus: Equatable, Codable, Sendable {
    case working
    case replied(String)
}
