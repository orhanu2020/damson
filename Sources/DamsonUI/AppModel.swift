import SwiftUI
import Combine
import AppKit
import UserNotifications
import DamsonSupport
import DamsonStore
import DamsonTools
import DamsonCore
@_exported import DamsonService
import DamsonServer

/// The menu-bar app's model: owns the engine, the headless service and the local web server.
/// Everything else is in the browser; this only notifies, plays sounds and opens Damson in the browser.
@MainActor
public final class AppModel: ObservableObject {
    public let engine: DamsonEngine
    public let service: DamsonService
    /// The local web server for the browser UI (nil until started, or if it could not start).
    @Published public private(set) var webServer: DamsonServer?
    private var started = false
    private var cancellables = Set<AnyCancellable>()

    public var approvals: [ApprovalRequest] { service.approvals }
    public var settings: DamsonSettings {
        get { service.settings }
        set { service.updateSettings(newValue) }
    }
    public var notice: String {
        get { service.notice }
        set { service.notice = newValue }
    }

    public init() {
        let loaded = DamsonSettings.load()
        var startupNotice = ""
        let store: DamsonStore
        do {
            store = try DamsonStore()
        } catch {
            startupNotice = "Could not open the database (\(error.localizedDescription)). Using temporary storage."
            // An in-memory database cannot fail to open in practice.
            store = (try? DamsonStore.inMemory()) ?? (try! DamsonStore(path: ":memory:"))
        }
        self.engine = DamsonEngine(store: store, settings: loaded)
        self.service = DamsonService(engine: engine, settings: loaded)
        service.notice = startupNotice
        service.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        Task { await self.start() }
    }

    // MARK: Startup

    private func start() async {
        guard !started else { return }
        started = true
        let stream = service.subscribe()
        Task { [weak self] in
            for await event in stream { await self?.handle(event) }
        }
        requestNotificationPermission()
        Task { await self.startWebServer() }
        await service.start()
    }

    // MARK: Web UI

    /// Starts the browser UI's server on 127.0.0.1 (the saved port if free, else a new one, saved), then opens Damson
    /// in the browser: Damson has no windows. The token is read from the Keychain off the main thread, because macOS
    /// may ask the user first ("Damson wants to use your confidential information"), and the app must not hang meanwhile.
    private func startWebServer() async {
        notice = "Starting… If macOS asks to let Damson use its Keychain item, choose Always Allow."
        let token = await Task.detached { SessionToken.loadOrCreate() }.value
        if notice.hasPrefix("Starting…") { notice = "" }
        let port = PortPicker.choose(saved: settings.webPort)
        guard port > 0 else { notice = "The web server could not find a free port."; return }
        if settings.webPort != port { var s = settings; s.webPort = port; settings = s }
        let server = DamsonServer(service: service, port: port, token: token, webRoot: DamsonServer.defaultWebRoot())
        server.start { [weak self] error in
            Task { @MainActor in
                self?.notice = "The web server stopped: \(error.localizedDescription)"
                self?.webServer = nil
            }
        }
        webServer = server
        DebugLog.write("Web: http://127.0.0.1:\(port)")
        try? await Task.sleep(nanoseconds: 500_000_000)
        openInBrowser()
    }

    /// Opens Damson in the default browser, signed in.
    public func openInBrowser() {
        guard let url = webServer?.url else { return }
        NSWorkspace.shared.open(url)
    }

    /// A new session token: every open browser tab has to be opened again from the menu bar.
    public func resetBrowserAccess() {
        webServer?.setToken(SessionToken.reset())
    }

    // MARK: Events

    /// The Mac's own reactions to service events: a sound and a notification when Damson needs the user.
    private func handle(_ event: ServiceEvent) {
        switch event {
        case .approvalRequested(let a):
            chime()
            postSystemNotification(title: "Damson needs approval", body: a.summary)
        case .projectUpdated(let p):
            if let gate = p.steps.first(where: { $0.status == .waiting }), !notifiedGates.contains(p.id + gate.id) {
                notifiedGates.insert(p.id + gate.id)
                chime()
                postSystemNotification(title: "\(p.name): approval needed", body: gate.title)
            } else if !p.steps.contains(where: { $0.status == .waiting }) {
                notifiedGates = notifiedGates.filter { !$0.hasPrefix(p.id) }
            }
            // A team that paused on its own (a failure, a task that keeps coming back) needs the user.
            if p.team == .paused, !p.pauseReason.isEmpty,
               ![DamsonService.pausedByYou, DamsonService.stoppedByYou].contains(p.pauseReason),
               notifiedPauses.insert(p.id + p.pauseReason).inserted {
                chime()
                postSystemNotification(title: "\(p.name): paused", body: p.pauseReason)
            } else if p.team != .paused {
                notifiedPauses = notifiedPauses.filter { !$0.hasPrefix(p.id) }
            }
            // The next sprint waits for the user to start it.
            let next = (p.sprints.map(\.number).max() ?? 0) + 1
            if p.team == .ready, notifiedReady.insert("\(p.id)#\(next)").inserted {
                chime()
                postSystemNotification(title: "\(p.name): sprint \(next) is ready",
                                       body: "\(p.nextSprintSize) task\(p.nextSprintSize == 1 ? "" : "s"). Add tasks if you like, then start it.")
            }
        default:
            break
        }
    }

    private var notifiedGates: Set<String> = []
    private var notifiedPauses: Set<String> = []
    private var notifiedReady: Set<String> = []

    private func chime() {
        guard settings.soundsEnabled && settings.soundOnNeedsInput else { return }
        NSSound(named: NSSound.Name("Ping"))?.play()
    }

    // MARK: System notifications (only when running as a proper .app bundle)

    private func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    private func postSystemNotification(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(body.prefix(200))
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    // MARK: Sandbox browser (the agents' browser tool)

    public func showSandboxBrowser() {
        SandboxBrowser.shared.showWindow()
    }

    public func clearBrowserData() {
        Task { await SandboxBrowser.shared.clearData() }
    }

    // MARK: Menu bar

    public var menuBadge: String {
        let waiting = approvals.count + service.projects.reduce(0) { $0 + $1.steps.filter { $0.status == .waiting }.count }
        let paused = service.projects.filter { $0.team == .paused && ![DamsonService.pausedByYou, DamsonService.stoppedByYou].contains($0.pauseReason) }.count
        var parts: [String] = []
        if waiting > 0 { parts.append("\(waiting) approval\(waiting == 1 ? "" : "s") waiting") }
        if paused > 0 { parts.append("\(paused) project\(paused == 1 ? "" : "s") paused") }
        let ready = service.projects.filter { $0.team == .ready }.count
        if ready > 0 { parts.append("\(ready) sprint\(ready == 1 ? "" : "s") ready to start") }
        return parts.joined(separator: ", ")
    }

    public func shutdown() {
        webServer?.stop()
        service.shutdown()
    }
}
