import Foundation

/// What the server does with a request, before any route runs.
public enum AccessDecision: Equatable, Sendable {
    case allow
    /// Wrong Host (DNS rebinding) or a foreign Origin (another site, another local page).
    case forbidden(String)
    /// No session cookie, or a wrong one.
    case unauthorized
}

/// Decides whether a request may reach Damson. The server runs commands on this Mac, so only the Damson UI
/// opened from the app (it holds the session cookie) on 127.0.0.1 or localhost at our port gets through.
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

    public func check(host: String?, origin: String?, cookieToken: String?) -> AccessDecision {
        if let reason = hostAndOriginOK(host: host, origin: origin) { return .forbidden(reason) }
        guard let cookieToken, Self.constantTimeEqual(cookieToken, token) else { return .unauthorized }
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
