import Foundation
import Security

/// The browser's key to Damson: random, kept in the Keychain across launches, replaced by "Reset browser access".
public enum SessionToken {
    static let service = "app.damson.web"
    static let account = "session"

    /// 32 random bytes, base64url without padding.
    public static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "No secure random numbers")
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// The saved token, or a new one (saved). If the user does not allow Keychain access, a token for this launch only:
    /// tabs then need the menu's Open Damson again after a restart.
    public static func loadOrCreate() -> String {
        switch read() {
        case .found(let existing): return existing
        case .missing:
            let token = random()
            write(token)
            return token
        case .denied:
            return random()
        }
    }

    /// A new token: every open browser tab must be opened again from the app.
    @discardableResult
    public static func reset() -> String {
        let token = random()
        write(token)
        return token
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private enum ReadResult { case found(String), missing, denied }

    private static func read() -> ReadResult {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess, let data = item as? Data, let token = String(data: data, encoding: .utf8) else { return .denied }
        return .found(token)
    }

    private static func write(_ token: String) {
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
