import Foundation
import DamsonProviders
import DamsonTools

public enum Verbosity: String, Codable, CaseIterable, Sendable {
    case brief
    case normal
    case detailed

    public var title: String { rawValue.capitalized }
}

public enum AssistantStyle: String, Codable, CaseIterable, Sendable {
    case formal
    case friendly

    public var title: String { rawValue.capitalized }
}

/// All user-adjustable settings. Decoding is lenient so new fields never wipe old settings.
public struct DamsonSettings: Codable, Equatable, Sendable {
    public var routing: RoutingTable = .claudeDefault
    public var verbosity: Verbosity = .brief
    public var style: AssistantStyle = .formal

    // Notifications
    public var soundsEnabled: Bool = true
    public var soundOnNeedsInput: Bool = true


    // Trust and workspace
    public var trustLevel: TrustLevel = .ask
    public var workspacePath: String = "~/Projects"

    // Helpers

    // Providers
    public var ollamaURL: String = "http://localhost:11434"

    // Web UI: the local port the browser opens (chosen on first launch).
    public var webPort: Int? = nil

    public init() {}

    /// The workspace folder as a URL, or nil when none is set.
    public var workspaceURL: URL? {
        let trimmed = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath).standardizedFileURL
    }

    enum CodingKeys: String, CodingKey {
        case routing, verbosity, style
        case soundsEnabled, soundOnNeedsInput
        case ollamaURL, trustLevel, workspacePath, webPort
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try c.decodeIfPresent(RoutingTable.self, forKey: .routing) { routing = v }
        if let v = try c.decodeIfPresent(Verbosity.self, forKey: .verbosity) { verbosity = v }
        if let v = try c.decodeIfPresent(AssistantStyle.self, forKey: .style) { style = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .soundsEnabled) { soundsEnabled = v }
        if let v = try c.decodeIfPresent(Bool.self, forKey: .soundOnNeedsInput) { soundOnNeedsInput = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .ollamaURL) { ollamaURL = v }
        if let v = try c.decodeIfPresent(TrustLevel.self, forKey: .trustLevel) { trustLevel = v }
        if let v = try c.decodeIfPresent(String.self, forKey: .workspacePath) { workspacePath = v }
        if let v = try c.decodeIfPresent(Int.self, forKey: .webPort) { webPort = v }
    }

    // MARK: Persistence in UserDefaults

    private static let defaultsKey = "app.damson.settings.v1"

    public static func load() -> DamsonSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(DamsonSettings.self, from: data) else {
            return DamsonSettings()
        }
        return settings
    }

    public func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
