import Foundation
import DamsonSupport
import DamsonTools
import DamsonCore

/// Runs one agent on a task (tests set `DamsonService.agentRunner` to play the agents).
public typealias AgentRunner = @MainActor (_ person: Person, _ instruction: String, _ directory: URL, _ stage: String) async throws -> String

extension DamsonService {
    func runAgent(_ person: Person, instruction: String, directory: URL, stage: String, policy: TaskPolicy,
                  images: [Data], onTool: @escaping @Sendable (String) -> Void) async throws -> String {
        if let agentRunner { return try await agentRunner(person, instruction, directory, stage) }
        return try await engine.runTask(as: person, company: company, instruction: instruction, directory: directory,
                                        stage: stage, policy: policy, images: images, onTool: onTool)
    }

    func project(_ id: String) -> Project? { projects.first { $0.id == id } }

    public static let stoppedByYou = "Stopped by you."

    static func stuckReason(_ stuck: [BacklogTask]) -> String {
        "\(stuck.map(\.id).joined(separator: ", ")) came back twice. Change it, delete it or press Resume to try once more."
    }

    // MARK: The team loop

    /// Kickoff once, then the open sprint. Before every new sprint the team waits for the user (`ready`), so they can
    /// add tasks first; `beginNext` is the user's "start the next sprint". Stops when paused or something waits for the user.
    func runTeam(_ id: String, beginNext: Bool) async {
        var beginNext = beginNext
        while !Task.isCancelled {
            guard let p = project(id), p.team != .paused else { return }
            if let part = KickoffPart.allCases.first(where: { !p.kickoffDone.contains($0) }) {
                if p.team != .kickoff { update(id) { $0.team = .kickoff } }
                guard await runKickoffPart(part, projectID: id) else { return }
                beginNext = false
                continue
            }
            if p.currentSprint == nil {
                if p.backlog.isEmpty { goIdle(id); return }
                if !beginNext { makeReady(id); return }
                beginNext = false
                if p.team != .running { update(id) { $0.team = .running } }
                guard beginSprint(id) else { goIdle(id); return }
            } else if p.team != .running {
                update(id) { $0.team = .running }
            }
            let stop = await runDrawing(id)
            if stop == .sprintEnded { continue }            // e.g. a gate was rejected while a step ran
            guard stop == .finished || stop == .checkFailed, let q = project(id), let sprint = q.currentSprint else { return }
            let result = q.sprintOutcome
            let archived = archiveSprint(id, number: sprint.number, since: sprint.startedAt)
            let reason = q.qualityReport.map { ProjectFlow.sprintArchive(sprint.number) + "/" + ($0 as NSString).lastPathComponent }
                .flatMap { archived.contains($0) ? $0 : nil } ?? ""
            finishSprint(id, result, reason: reason)
            if result == .returned, let stuck = project(id)?.stuckTasks, !stuck.isEmpty {
                pauseTeam(id, reason: Self.stuckReason(stuck))
                return
            }
        }
    }

    enum DrawingStop {
        case finished
        /// A review, test or custom check failed with no branch for it: the sprint ends here, nothing after it runs.
        case checkFailed
        /// The sprint that was open when the drawing started was ended meanwhile (a rejected gate).
        case sprintEnded
        case blocked, stopped
    }

    /// Runs the drawing for the open sprint: every step whose incoming edges are decided, one after another.
    func runDrawing(_ id: String) async -> DrawingStop {
        let opened = project(id)?.currentSprint?.number
        while true {
            if Task.isCancelled { pauseTeam(id, reason: Self.stoppedByYou); return .stopped }
            guard let p = project(id) else { return .stopped }
            if p.currentSprint?.number != opened { return .sprintEnded }
            if p.team == .paused { return .stopped }
            let skip = ProjectFlow.toSkip(in: p)
            if !skip.isEmpty {
                for s in skip {
                    updateStep(id, s) { $0.status = .skipped }
                    log(id, "\u{21B7} \(p.step(s)?.title ?? s): skipped, its branch was not taken.")
                }
                continue
            }
            guard let next = ProjectFlow.ready(in: p).first, let step = p.step(next) else {
                return p.isFinished ? .finished : .blocked
            }
            if step.kind == .approval {
                updateStep(id, step.id) { $0.status = .waiting }
                log(id, "\u{23F8} \(step.title): waiting for your approval.")
                continue
            }
            guard await runStep(step, projectID: id) else {
                if Task.isCancelled { pauseTeam(id, reason: Self.stoppedByYou) }
                else { pauseTeam(id, reason: "\(step.title): \(project(id)?.step(step.id)?.error ?? "failed")") }
                return .stopped
            }
            if let q = project(id), q.currentSprint?.number == opened, let s = q.step(step.id), s.status == .done, s.badVerdict,
               [.review, .test, .task].contains(s.kind),
               !q.edges.contains(where: { $0.from == s.id && !$0.loop && $0.condition == .fail }) {
                return .checkFailed
            }
        }
    }

    // MARK: Kickoff

    func runKickoffPart(_ part: KickoffPart, projectID id: String) async -> Bool {
        guard let project = project(id) else { return false }
        let step = ProjectFlow.kickoffStep(part)
        let title = part == .analysis ? "Kickoff: analysis and backlog" : "Kickoff: high-level design"
        guard let (team, agent) = ProjectFlow.agents(for: step, in: company).first else {
            pauseTeam(id, reason: "\(title): no agent with the \(step.role?.title ?? "right") capability. Add one on the Agents page.")
            return false
        }
        let outputs = ProjectFlow.kickoffOutputs(part)
        for f in outputs { try? FileManager.default.removeItem(at: project.folderURL.appendingPathComponent(f)) }
        log(id, "\u{25B6} \(title): \(agent.name) (\(team.name)) started")
        let policy: TaskPolicy = project.mode == .plan ? .plan(writable: outputs) : project.mode.policy(for: step)
        let images = ProjectFlow.exampleFiles(in: project).prefix(ProjectFlow.maxInlineExamples)
            .compactMap { try? Data(contentsOf: project.folderURL.appendingPathComponent($0)) }
        personStatus[agent.id] = .working
        defer { personStatus[agent.id] = nil }
        do {
            _ = try await runAgent(agent, instruction: ProjectFlow.kickoffInstruction(part, project: project), directory: project.folderURL,
                                   stage: step.id, policy: policy, images: images) { [weak self] tool in
                Task { @MainActor in self?.log(id, "   \(agent.firstName): \(tool)") }
            }
        } catch {
            pauseTeam(id, reason: Task.isCancelled || error is CancellationError ? Self.stoppedByYou : "\(title): \(error.localizedDescription)")
            return false
        }
        for f in outputs {
            let size = (try? FileManager.default.attributesOfItem(atPath: project.folderURL.appendingPathComponent(f).path)[.size] as? Int) ?? 0
            guard size > 0 else { pauseTeam(id, reason: "\(title): \(agent.name) finished but did not write \(f)."); return false }
        }
        if part == .analysis {
            let text = (try? String(contentsOf: project.folderURL.appendingPathComponent(ProjectFlow.backlogJSONFile), encoding: .utf8)) ?? ""
            guard let items = ProjectFlow.parseBacklog(text) else {
                pauseTeam(id, reason: "\(title): \(ProjectFlow.backlogJSONFile) is missing or is not a JSON list of tasks.")
                return false
            }
            update(id) { $0.addKickoffTasks(items); $0.kickoffDone.append(.analysis) }
            log(id, "\u{2713} \(title): \(items.count) task\(items.count == 1 ? "" : "s") in the backlog.")
        } else {
            update(id) { $0.kickoffDone.append(.design) }
            log(id, "\u{2713} \(title) done.")
        }
        writeBacklogFiles(id)
        return true
    }

    // MARK: Sprints

    /// Opens the next sprint: picks tasks, resets the drawing, writes sprint.md. False when the backlog is empty.
    func beginSprint(_ id: String) -> Bool {
        var opened: Sprint?
        update(id) { p in
            guard let s = p.startSprint() else { return }
            opened = s
            for i in p.steps.indices {
                p.steps[i].status = .pending; p.steps[i].error = ""; p.steps[i].summary = ""; p.steps[i].badVerdict = false
                p.steps[i].round = 0; p.steps[i].feedback = ""
            }
            for i in p.edges.indices { p.edges[i].rounds = 0 }
        }
        guard let s = opened else { return false }
        writeBacklogFiles(id)
        log(id, "\u{25B6} Sprint \(s.number) started: \(s.taskIDs.joined(separator: ", ")).")
        return true
    }

    /// Ends the open sprint and keeps the backlog files current.
    func finishSprint(_ id: String, _ result: SprintResult, reason: String) {
        guard let n = project(id)?.currentSprint?.number else { return }
        update(id) { $0.endSprint(result, reason: reason) }
        writeBacklogFiles(id)
        log(id, result == .done ? "\u{2605} Sprint \(n) done." : "\u{21BA} Sprint \(n) returned its tasks to the backlog\(reason.isEmpty ? "" : ": \(reason)").")
    }

    /// Copies the reports and deploy notices written during the sprint into reports/sprints/sprint-NN/.
    @discardableResult
    func archiveSprint(_ id: String, number: Int, since: Date) -> [String] {
        guard let p = project(id) else { return [] }
        let fm = FileManager.default
        let target = ProjectFlow.sprintArchive(number)
        let targetURL = p.folderURL.appendingPathComponent(target)
        var copied: [String] = []
        for folder in ["reports", "deploy"] {
            let dir = p.folderURL.appendingPathComponent(folder)
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !name.hasPrefix(".") {
                let url = dir.appendingPathComponent(name)
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                guard attrs?[.type] as? FileAttributeType == .typeRegular,
                      let modified = attrs?[.modificationDate] as? Date, modified >= since else { continue }
                try? fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                let dest = targetURL.appendingPathComponent(name)
                try? fm.removeItem(at: dest)
                if (try? fm.copyItem(at: url, to: dest)) != nil { copied.append("\(target)/\(name)") }
            }
        }
        return copied
    }

    func goIdle(_ id: String) {
        update(id) { $0.team = .idle }
        log(id, "Idle: the backlog is empty. Add tasks to continue.")
    }

    /// The team waits for the user to start the next sprint.
    func makeReady(_ id: String) {
        guard let p = project(id) else { return }
        let number = (p.sprints.map(\.number).max() ?? 0) + 1
        update(id) { $0.team = .ready; $0.pauseReason = "" }
        log(id, "\u{23F8} Sprint \(number) is ready with \(p.nextSprintSize) task\(p.nextSprintSize == 1 ? "" : "s"). Add tasks if you like, then start it.")
    }

    func pauseTeam(_ id: String, reason: String) {
        update(id) { $0.team = .paused; $0.pauseReason = reason }
        log(id, "\u{23F8} Paused: \(reason)")
    }

    /// Keeps handoff/backlog.md (and handoff/sprint.md while a sprint is open) current for agents.
    func writeBacklogFiles(_ id: String) {
        guard let p = project(id) else { return }
        let handoff = p.folderURL.appendingPathComponent("handoff")
        try? FileManager.default.createDirectory(at: handoff, withIntermediateDirectories: true)
        try? ProjectFlow.backlogMarkdown(p).write(to: p.folderURL.appendingPathComponent(ProjectFlow.backlogFile), atomically: true, encoding: .utf8)
        let sprint = ProjectFlow.sprintMarkdown(p)
        if !sprint.isEmpty {
            try? sprint.write(to: p.folderURL.appendingPathComponent(ProjectFlow.sprintFile), atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Pause, resume, relaunch

extension DamsonService {
    public static let pausedByYou = "Paused by you."
    static let restartedReason = "Damson was restarted while this project was running."

    /// The team finishes the step it is on, then stops.
    public func pauseProject(_ id: String) {
        guard let p = project(id), p.team == .running || p.team == .kickoff else { return }
        pauseTeam(id, reason: Self.pausedByYou)
    }

    /// Carries on where the team stopped (the kickoff, the open sprint, or the next sprint).
    public func resumeProject(_ id: String) {
        startProject(id)
    }

    /// After a launch: nothing runs by itself. Projects that were running come back paused; older projects get sprints.
    func prepareProjectsAfterLaunch() {
        for p in projects {
            let analysis = FileManager.default.fileExists(atPath: p.folderURL.appendingPathComponent("handoff/01-analysis-and-requirements.md").path)
            update(p.id) { q in
                q.migrateToSprints(analysisFileExists: analysis)
                guard q.team == .running || q.team == .kickoff else { return }
                q.team = .paused
                q.pauseReason = Self.restartedReason
                for i in q.steps.indices where q.steps[i].status == .running { q.steps[i].status = .pending }
            }
        }
    }
}

// MARK: - Backlog actions (allowed while the team runs)

extension DamsonService {
    /// Adds a task at the bottom of the backlog. An idle team gets ready for the next sprint (it waits for the user). nil for an empty title.
    @discardableResult
    public func addTask(_ projectID: String, title: String, details: String) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, project(projectID) != nil else { return nil }
        var id: String?
        update(projectID) { id = $0.addTask(title: title, details: details.trimmingCharacters(in: .whitespacesAndNewlines)) }
        writeBacklogFiles(projectID)
        if project(projectID)?.team == .idle, !isRunning(projectID) { makeReady(projectID) }
        return id
    }

    public func editTask(_ projectID: String, _ taskID: String, title: String?, details: String?) -> Bool {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let title, title.isEmpty { return false }
        var ok = false
        update(projectID) { ok = $0.editTask(taskID, title: title, details: details?.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if ok { writeBacklogFiles(projectID) }
        return ok
    }

    public func moveTask(_ projectID: String, _ taskID: String, to index: Int) -> Bool {
        var ok = false
        update(projectID) { ok = $0.moveTask(taskID, toBacklogIndex: index) }
        if ok { writeBacklogFiles(projectID) }
        return ok
    }

    public func deleteTask(_ projectID: String, _ taskID: String) -> Bool {
        var ok = false
        update(projectID) { ok = $0.dropTask(taskID) }
        if ok { writeBacklogFiles(projectID) }
        return ok
    }

    public func setPlannedSprints(_ projectID: String, _ n: Int) {
        update(projectID) { $0.setPlannedSprints(n) }
    }
}
