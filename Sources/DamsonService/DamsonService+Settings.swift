import Foundation
import DamsonSupport
import DamsonProviders
import DamsonTools
import DamsonCore

extension DamsonService {
    // MARK: Lifecycle

    /// Starts background work: approvals from the engine, picking up projects.json changes, MCP servers and local models.
    /// `loadExternal: false` skips MCP and Ollama (tests).
    public func start(loadExternal: Bool = true) async {
        guard !started else { return }
        started = true
        approvals = engine.pendingApprovals()
        let stream = engine.bus.subscribe()
        background.append(Task { [weak self] in
            for await event in stream { await self?.handle(event) }
        })
        background.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await self?.syncProjectsFromDisk()
            }
        })
        guard loadExternal else { return }
        refreshOllamaModels()
        mcpLog = await engine.loadMCP()
    }

    public func shutdown() {
        for t in background { t.cancel() }
        background.removeAll()
        for t in projectTasks.values { t.cancel() }
        engine.mcp.shutdown()
    }

    private func handle(_ event: DamsonEvent) {
        switch event {
        case .approvalRequested(let a):
            guard !approvals.contains(where: { $0.id == a.id }) else { return }
            approvals.append(a)
            events.publish(.approvalRequested(a))
        case .approvalResolved(let a, _):
            approvals.removeAll { $0.id == a.id }
            events.publish(.approvalResolved(id: a.id))
        case .log:
            break
        }
    }

    public func resolveApproval(id: String, _ decision: ApprovalDecision) {
        engine.resolveApproval(id: id, decision: decision)
    }

    // MARK: Settings

    public func updateSettings(_ new: DamsonSettings) {
        guard new != settings else { return }
        settings = new
        saveSettings(new)
        engine.updateSettings(new)
        events.publish(.settingsUpdated(new))
    }

    /// One click: route chat to local Ollama models (no Claude API key needed).
    public func useLocalModelsOnly() {
        let installed = ollamaModels
        guard !installed.isEmpty else {
            localPresetMessage = "No local models found. Start Ollama and pull a model first, then press Refresh local models."
            return
        }
        let assistant = installed.first(where: { $0 == "qwen3.6:35b-a3b" })
            ?? installed.first(where: { $0.contains("35b-a3b") })
            ?? installed.first(where: { $0.hasPrefix("qwen3") && !$0.contains("coder") })
            ?? installed[0]
        var s = settings
        s.routing = RoutingTable.allLocal(assistant: assistant)
        updateSettings(s)
        localPresetMessage = "Chat now uses the local model \(assistant)."
    }

    public func refreshOllamaModels() {
        let url = URL(string: settings.ollamaURL) ?? URL(string: "http://localhost:11434")!
        Task {
            let names = await OllamaProvider.installedModels(baseURL: url)
            self.ollamaModels = names
        }
    }

    public func reloadMCP() {
        Task {
            let log = await engine.loadMCP()
            self.mcpLog = log
        }
    }
}
