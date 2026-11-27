import SwiftUI
import Combine
import AppKit
import UserNotifications
import DamsonSupport
import DamsonProviders
import DamsonStore
import DamsonTools
import DamsonCore
@_exported import DamsonService
import DamsonServer
import DamsonVoice


/// The app's single source of truth for the UI. Owns the engine and the voice controller,
/// so everything keeps running when the window is closed.
@MainActor
public final class AppModel: ObservableObject {
    public let engine: DamsonEngine
    public let voice: VoiceController
    public let voiceStatus: VoiceStatus

    /// The headless app model: company, projects, chats. The views read it through the properties below.
    public let service: DamsonService
    public var company: Company {
        get { service.company }
        set { service.company = newValue }
    }
    public var skills: [SkillInfo] { service.skills }
    public var personStatus: [String: PersonStatus] { service.personStatus }
    var projects: [Project] { service.projects }
    var projectLog: [String: [String]] { service.projectLog }
    @Published public var selectedPeople: Set<String> = []
    // Projects (the delivery process)
    /// The project shown on the Projects page (chosen in the sidebar), and the New project sheet.
    @Published var selectedProjectID: String?
    @Published var showNewProject = false
    /// Set to open a project from another page (the sidebar follows).
    @Published var openProject: String?
    /// An agent being created from a process step: it is added to that step when saved.
    var pendingStepAgent: (project: String, step: String)?
    @Published var companySheet: CompanySheet?
    /// The local web server for the browser UI (nil until started, or if it could not start).
    public private(set) var webServer: DamsonServer?
    /// Commands in flight whose replies are spoken.
    var speakingCommands = 0
    /// True while the Company tab is open: spoken commands naming a person or team go there instead of the chat.
    public var companyViewActive = false
    public var approvals: [ApprovalRequest] { service.approvals }
    public var settings: DamsonSettings {
        get { service.settings }
        set { service.updateSettings(newValue) }
    }
    public var notice: String {
        get { service.notice }
        set { service.notice = newValue }
    }
    public var mcpLog: [String] { service.mcpLog }
    public var ollamaModels: [String] { service.ollamaModels }
    public var localPresetMessage: String { service.localPresetMessage }

    /// True when at least one role is routed to Claude (your Claude subscription through Claude Code).
    public var usesClaude: Bool {
        return settings.routing.usesProviders.contains(ClaudeCodeProvider.providerID)
    }

    private let hotKey = GlobalHotKey(id: 1)          // Control+Option+Space: hold to talk
    private let conversationKey = GlobalHotKey(id: 2) // Control+Option+D: start/stop hands-free conversation
    private var started = false
    private var cancellables = Set<AnyCancellable>()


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
        let status = VoiceStatus()
        self.voiceStatus = status
        self.voice = VoiceController(status: status)
        self.service = DamsonService(engine: engine, settings: loaded)
        service.notice = startupNotice
        let voice = self.voice
        service.onReplySentence = { [weak self] sentence in
            Task { @MainActor in if (self?.speakingCommands ?? 0) > 0 { voice.speak(sentence) } }
        }
        service.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)

        Task { await self.start() }
    }

    // MARK: Startup

    private func start() async {
        guard !started else { return }
        started = true

        let stream = service.subscribe()
        Task { [weak self] in
            for await event in stream {
                await self?.handle(event)
            }
        }

        voice.onUtterance = { [weak self] text in
            await self?.handleVoiceUtterance(text)
        }
        applyVoiceConfig()

        hotKey.onPress = { [weak self] in
            Task { @MainActor in self?.hotKeyPressed() }
        }
        hotKey.onRelease = { [weak self] in
            Task { @MainActor in self?.voice.pushToTalkUp() }
        }
        hotKey.register()
        conversationKey.onPress = { [weak self] in
            Task { @MainActor in self?.conversationKeyPressed() }
        }
        conversationKey.registerConversationShortcut()

        requestNotificationPermission()
        startWebServer()
        if settings.listeningAtLaunch { voice.startListening() }
        await service.start()
    }

    // MARK: Settings


    private func applyVoiceConfig() {
        var c = VoiceConfig()
        c.idleTimeout = settings.idleTimeoutSeconds
        c.bargeIn = settings.bargeInEnabled
        c.locale = settings.speechLocale
        c.voiceIdentifier = settings.voiceIdentifier
        c.speechRate = settings.speechRate
        c.endSilence = settings.endSilenceSeconds
        c.voiceOutput = settings.voiceOutputEnabled
        c.allowServerRecognition = settings.allowServerSpeechRecognition
        c.echoCancellation = settings.echoCancellation
        c.microphoneUID = settings.microphoneUID
        DebugLog.setPath(settings.debugLogPath)
        voice.updateConfig(c)
    }

    // MARK: Web UI

    /// Starts the browser UI's server on 127.0.0.1: the saved port if free, else a new one (saved).
    private func startWebServer() {
        let port = PortPicker.choose(saved: settings.webPort)
        guard port > 0 else { notice = "The web server could not find a free port."; return }
        if settings.webPort != port { var s = settings; s.webPort = port; settings = s }
        let server = DamsonServer(service: service, port: port, token: SessionToken.loadOrCreate(), webRoot: DamsonServer.defaultWebRoot())
        server.start { [weak self] error in
            Task { @MainActor in
                self?.notice = "The web server stopped: \(error.localizedDescription)"
                self?.webServer = nil
            }
        }
        webServer = server
        DebugLog.write("Web: http://127.0.0.1:\(port)")
    }

    /// Opens the browser UI, signed in.
    public func openInBrowser() {
        guard let url = webServer?.url else { return }
        NSWorkspace.shared.open(url)
    }

    /// A new session token: every open browser tab has to be opened again from here.
    public func resetBrowserAccess() {
        webServer?.setToken(SessionToken.reset())
    }

    public func useLocalModelsOnly() { service.useLocalModelsOnly() }
    public func refreshOllamaModels() { service.refreshOllamaModels() }
    public func reloadMCP() { service.reloadMCP() }

    // MARK: Voice input

    private func handleVoiceUtterance(_ text: String) async {
        DebugLog.write("utterance sent to Damson: '\(text)'")
        _ = await runCompanyCommand(text, speak: true, viaVoice: true)
    }

    // MARK: Voice

    /// Mutes or unmutes Damson's spoken replies. Muting also cuts off whatever is being said right now.
    public func toggleSpeech() {
        settings.voiceOutputEnabled.toggle()
        if !settings.voiceOutputEnabled { voice.stopSpeaking() }
    }

    /// "Start listening" opens a hands-free conversation right away.
    public func toggleListening() {
        if voiceStatus.mode == .off {
            voice.beginConversation()
        } else {
            voice.stopListening()
        }
    }

    public func startConversation() {
        voice.beginConversation()
    }

    /// Microphone button in the chat: start a hands-free conversation, or end the current one.
    public func toggleConversation() { conversationKeyPressed() }

    /// Control+Option+D: start or stop listening, press again to end the conversation.
    private func conversationKeyPressed() {
        switch voiceStatus.mode {
        case .off:
            voice.beginConversation()
        case .listening, .thinking, .speaking:
            voice.endConversation()
        }
    }

    private func hotKeyPressed() {
        if voiceStatus.mode == .off {
            voice.beginConversation()
        } else {
            voice.pushToTalkDown()
        }
    }

    // MARK: Approvals

    public func resolve(_ request: ApprovalRequest, _ decision: ApprovalDecision) {
        service.resolveApproval(id: request.id, decision)
    }

    // MARK: Events

    /// The Mac app's own reactions to service events: sounds, spoken alerts, notifications, voice settings.
    private func handle(_ event: ServiceEvent) {
        switch event {
        case .approvalRequested(let a):
            alert(sound: settings.soundOnNeedsInput, name: "Ping",
                  speak: settings.speakNeedsInput,
                  text: "I need your approval. \(a.summary). Say approve, or deny.")
            postSystemNotification(title: "Damson needs approval", body: a.summary)

        case .settingsUpdated:
            applyVoiceConfig()
        default:
            break
        }
    }

    private func alert(sound: Bool, name: String, speak: Bool, text: String) {
        if settings.soundsEnabled && sound {
            NSSound(named: NSSound.Name(name))?.play()
        }
        if speak && settings.voiceOutputEnabled {
            voice.announce(text)
        }
    }

    // MARK: System notifications (only when running as a proper .app bundle)

    private func requestNotificationPermission() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    private func postSystemNotification(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(body.prefix(200))
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    // MARK: Browser sandbox

    public func showSandboxBrowser() {
        SandboxBrowser.shared.showWindow()
    }

    public func clearBrowserData() {
        Task { await SandboxBrowser.shared.clearData() }
    }

    // MARK: Menu bar

    public var menuIcon: String {
        switch voiceStatus.mode {
        case .off: return "mic.slash"
        case .listening: return "waveform"
        case .thinking: return "ellipsis.bubble"
        case .speaking: return "speaker.wave.2"
        }
    }

    public var menuBadge: String {
        let waiting = approvals.count
        return waiting > 0 ? "\(waiting) approval\(waiting == 1 ? "" : "s") waiting" : ""
    }

    public func shutdown() {
        voice.stopListening()
        webServer?.stop()
        service.shutdown()
        hotKey.unregister()
        conversationKey.unregister()
    }
}
