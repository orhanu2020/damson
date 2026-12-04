import SwiftUI
import AppKit

/// The butler glyph for the menu bar. A small dot shows that something waits for the user.
enum MenuBarIcon {
    static let base: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }()

    static func image(waiting: Bool) -> NSImage? {
        guard let base = base else { return nil }
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            base.draw(in: NSRect(x: 1, y: 1, width: 16, height: 16), from: .zero, operation: .sourceOver, fraction: 1)
            if waiting {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: 16.5, y: 1.5, width: 5, height: 5)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

public struct MenuBarLabel: View {
    @ObservedObject var model: AppModel

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        if let image = MenuBarIcon.image(waiting: !model.menuBadge.isEmpty) {
            Image(nsImage: image)
        } else {
            Image(systemName: model.menuBadge.isEmpty ? "leaf" : "leaf.fill")
        }
    }
}

/// Damson lives in the browser; the menu bar opens it and shows what waits for you.
public struct MenuBarContent: View {
    @ObservedObject var model: AppModel

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        Text(model.webServer.map { "Damson · \($0.url.host() ?? "127.0.0.1"):\($0.port)" } ?? "Damson · web server not running")
        if !model.menuBadge.isEmpty {
            Text(model.menuBadge)
        }
        if !model.notice.isEmpty {
            Text(model.notice)
        }
        Divider()
        Button("Open Damson") { model.openInBrowser() }
            .keyboardShortcut("o")
            .disabled(model.webServer == nil)
        Button("Reset browser access") { model.resetBrowserAccess() }
            .disabled(model.webServer == nil)
        Divider()
        Button("Show agents' sandbox browser") { model.showSandboxBrowser() }
        Button("Clear sandbox browser data") { model.clearBrowserData() }
        Divider()
        Button("Quit Damson") {
            model.shutdown()
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

/// Keeps Damson running in the menu bar with no Dock icon. On first launch it opens Damson in the browser.
public final class DamsonAppDelegate: NSObject, NSApplicationDelegate {
    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // The agents' sandbox browser is a window: when it closes, go back to menu-bar only.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async {
                let visible = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }
                if visible.isEmpty { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}
