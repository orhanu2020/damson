import Foundation

/// Turns a relative path from a request into a file URL, only if it stays inside `root` (symlinks resolved).
public enum PathGuard {
    public static func resolve(_ relative: String, inside root: URL) -> URL? {
        let rel = relative.removingPercentEncoding ?? relative
        guard !rel.isEmpty, !rel.hasPrefix("/"), !rel.hasPrefix("~"), !rel.contains("\0") else { return nil }
        let parts = rel.split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0 == "." }) else { return nil }
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = base.appendingPathComponent(parts.joined(separator: "/")).standardizedFileURL.resolvingSymlinksInPath()
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard candidate.path.hasPrefix(basePath) else { return nil }
        return candidate
    }
}
