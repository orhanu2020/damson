import Foundation

/// What the server does with a request, before any route runs.
public enum AccessDecision: Equatable, Sendable {
    case allow
    /// Wrong Host (DNS rebinding) or a foreign Origin (another site, another local page).
    case forbidden(String)
    /// No session token, or a wrong one.
    case unauthorized
}

/// Decides whether a request may reach Damson. The server runs commands on this Mac, so only the Damson UI
/// opened from the app (it holds the session token) on 127.0.0.1 or localhost at our port gets through.
/// The token travels in `Authorization: Bearer` (REST) or the WebSocket subprotocol `auth.<token>`, never in a cookie:
/// browsers send localhost cookies to every port, including dev servers that agents start.
public struct AccessGuard: Sendable {
    public let port: Int
    public let token: String

    public init(port: Int, token: String) {
        self.port = port
        self.token = token
    }

    var allowedHosts: Set<String> { ["127.0.0.1:\(port)", "localhost:\(port)"] }

    public func hostAndOriginOK(host: String?, origin: String?) -> String? {
        guard let host, allowedHosts.contains(host.lowercased()) else { return "Wrong host." }
        if let origin, !allowedHosts.map({ "http://\($0)" }).contains(origin.lowercased()) { return "Requests from other sites are not allowed." }
        return nil
    }

    public func check(host: String?, origin: String?, token presented: String?) -> AccessDecision {
        if let reason = hostAndOriginOK(host: host, origin: origin) { return .forbidden(reason) }
        guard let presented, Self.constantTimeEqual(presented, token) else { return .unauthorized }
        return .allow
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in x.indices { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}
