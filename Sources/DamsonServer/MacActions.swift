import Foundation
import AppKit

/// Things only the Mac app can do for the browser: Finder, opening files with their app, the folder chooser.
public protocol MacActing: Sendable {
    func reveal(_ url: URL) async
    func open(_ url: URL) async
    /// Brings Damson forward and asks for a folder; nil when cancelled.
    func chooseFolder() async -> URL?
}

public struct MacActions: MacActing {
    public init() {}

    public func reveal(_ url: URL) async {
        await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    public func open(_ url: URL) async {
        _ = await MainActor.run { NSWorkspace.shared.open(url) }
    }

    public func chooseFolder() async -> URL? {
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.canCreateDirectories = true
            panel.prompt = "Use as workspace"
            return panel.runModal() == .OK ? panel.url : nil
        }
    }
}
