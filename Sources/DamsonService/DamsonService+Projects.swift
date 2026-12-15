import Foundation
import CoreGraphics
import DamsonSupport
import DamsonCore

extension DamsonService {
    // MARK: Teams for the process

    /// Creates the teams of the process that are missing, and gives their agents the right model, skills and tools.
    /// Agents that already have skills set are left as the user configured them.
    public func setupDeliveryTeams() {
        reloadSkills()
        ProjectFlow.applyPresets(to: &company, knownSkills: Set(skills.map { $0.id }),
                                 allTools: engine.tools.specs.map { $0.name }, newID: newPersonID)
    }

    func newPersonID() -> String { newID() }

    /// Agents are one pool for all projects, so a project sees the whole company.
    public func projectCompany(_ project: Project) -> Company { company }

    /// Roles used by the process that have no agent chosen and no agent with that capability (so the step cannot run).
    public func missingTeams(for project: Project) -> [TeamRole] {
        let roles = Set(project.steps.filter { $0.kind != .approval && $0.agentIDs.isEmpty }.compactMap { $0.role })
        return TeamRole.allCases.filter { role in
            roles.contains(role) && project.steps.contains { $0.role == role && $0.agentIDs.isEmpty && ProjectFlow.agent(for: $0, in: company) == nil }
        }
    }

    /// The agents who do a step (none for approvals).
    public func stepCrew(_ project: Project, _ step: FlowStep) -> [Person] {
        guard step.kind != .approval else { return [] }
        return ProjectFlow.agents(for: step, in: company).map { $0.person }
    }

    /// Everybody who can be given a step: the whole pool.
    public func projectAgents(_ project: Project) -> [Person] { company.allPeople }

    /// The projects in which an agent does at least one step, with the steps.
    public func usage(of personID: String) -> [(project: Project, steps: [FlowStep])] {
        projects.compactMap { p in
            let steps = p.steps.filter { s in stepCrew(p, s).contains { $0.id == personID } }
            return steps.isEmpty ? nil : (p, steps)
        }
    }

    /// The team new agents are added to (the agents page has no teams): the first with room, or a new one.
    public func homeTeamID() -> String? {
        if let t = company.teams.first(where: { $0.members.count < Company.maxMembers }) { return t.id }
        guard company.teams.count < Company.maxTeams else { return nil }
        addTeam(name: "Agents")
        return company.teams.last?.id
    }

    // MARK: Editing a project

    public func setMode(_ projectID: String, _ mode: ProjectMode) {
        update(projectID) { $0.mode = mode }
    }

    public func renameProject(_ projectID: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(projectID) { $0.name = trimmed }
    }

    public func setBrief(_ projectID: String, _ text: String) {
        update(projectID) { $0.brief = text }
        if let p = projects.first(where: { $0.id == projectID }) {
            prepareFolders(p)
            try? text.write(to: p.folderURL.appendingPathComponent("handoff/00-brief.md"), atomically: true, encoding: .utf8)
        }
    }

    public func addExamplePictures(_ projectID: String, _ pictures: [Data]) {
        guard let p = projects.first(where: { $0.id == projectID }) else { return }
        prepareFolders(p)
        let dir = p.folderURL.appendingPathComponent(ProjectFlow.examplesFolder)
        var n = ProjectFlow.exampleFiles(in: p).count + 1
        for data in pictures {
            var url = dir.appendingPathComponent(String(format: "example-%02d.png", n))
            while FileManager.default.fileExists(atPath: url.path) { n += 1; url = dir.appendingPathComponent(String(format: "example-%02d.png", n)) }
            try? data.write(to: url); n += 1
        }
        events.publish(.projectUpdated(p))
    }

    public func removeExample(_ projectID: String, file: String) {
        guard let p = projects.first(where: { $0.id == projectID }), file.hasPrefix(ProjectFlow.examplesFolder + "/"),
              !file.split(separator: "/").contains("..") else { return }
        try? FileManager.default.removeItem(at: p.folderURL.appendingPathComponent(file))
        events.publish(.projectUpdated(p))
    }

    public func setExampleLinks(_ projectID: String, _ links: [String]) {
        guard let p = projects.first(where: { $0.id == projectID }) else { return }
        prepareFolders(p)
        let url = p.folderURL.appendingPathComponent(ProjectFlow.linksFile)
        if links.isEmpty { try? FileManager.default.removeItem(at: url) }
        else { try? links.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) }
        events.publish(.projectUpdated(p))
    }

    // MARK: Editing the process (not while it runs)

    public func editStep(_ projectID: String, _ stepID: String, _ change: (inout FlowStep) -> Void) {
        guard !isRunning(projectID) else { return }
        updateStep(projectID, stepID, change)
    }

    /// Moving a step is only layout, so it is allowed while running.
    public func moveStep(_ projectID: String, _ stepID: String, to point: CGPoint) {
        updateStep(projectID, stepID) { $0.x = Double(max(0, point.x)); $0.y = Double(max(0, point.y)) }
    }

    @discardableResult
    public func addStep(_ projectID: String, kind: StepKind, at point: CGPoint) -> String? {
        guard !isRunning(projectID) else { return nil }
        var id: String?
        update(projectID) { id = $0.addStep(kind: kind, at: point) }
        return id
    }

    // Documents: the files steps write and read.
    @discardableResult
    public func addOutput(_ projectID: String, _ stepID: String) -> String? {
        guard !isRunning(projectID) else { return nil }
        var id: String?
        update(projectID) { id = $0.addOutput(to: stepID) }
        return id
    }

    public func renameOutput(_ projectID: String, _ stepID: String, _ docID: String, to path: String) {
        guard !isRunning(projectID) else { return }
        update(projectID) { $0.renameOutput(step: stepID, doc: docID, to: path) }
    }

    public func editOutput(_ projectID: String, _ stepID: String, _ docID: String, _ change: (inout FlowOutput) -> Void) {
        guard !isRunning(projectID) else { return }
        update(projectID) { p in
            if let i = p.steps.firstIndex(where: { $0.id == stepID }), let o = p.steps[i].outputs.firstIndex(where: { $0.id == docID }) { change(&p.steps[i].outputs[o]) }
        }
    }

    public func removeOutput(_ projectID: String, _ stepID: String, _ docID: String) {
        guard !isRunning(projectID) else { return }
        update(projectID) { $0.removeOutput(step: stepID, doc: docID) }
    }

    /// A document icon's position (layout only, allowed while running).
    public func moveDocument(_ projectID: String, _ stepID: String, _ docID: String, to point: CGPoint) {
        update(projectID) { p in
            guard let i = p.steps.firstIndex(where: { $0.id == stepID }) else { return }
            if docID == StepDocument.mainID { p.steps[i].docX = Double(point.x); p.steps[i].docY = Double(point.y) }
            else if let o = p.steps[i].outputs.firstIndex(where: { $0.id == docID }) { p.steps[i].outputs[o].x = Double(point.x); p.steps[i].outputs[o].y = Double(point.y) }
        }
    }

    @discardableResult
    public func addInput(_ projectID: String, to stepID: String, from: String, file: String) -> Bool {
        guard !isRunning(projectID) else { return false }
        var ok = false
        update(projectID) { ok = $0.addInput(to: stepID, from: from, file: file) }
        return ok
    }

    public func removeInput(_ projectID: String, from stepID: String, _ input: FlowInput) {
        guard !isRunning(projectID) else { return }
        update(projectID) { $0.removeInput(from: stepID, input) }
    }

    public func removeStep(_ projectID: String, _ stepID: String) {
        guard !isRunning(projectID) else { return }
        update(projectID) { $0.removeStep(stepID) }
    }

    @discardableResult
    public func connect(_ projectID: String, from: String, to: String, condition: EdgeCondition = .always, fromSide: FlowSide? = nil, toSide: FlowSide? = nil) -> Bool {
        guard !isRunning(projectID) else { return false }
        var ok = false
        update(projectID) { ok = $0.connect(from: from, to: to, condition: condition, fromSide: fromSide, toSide: toSide) }
        return ok
    }

    /// Moves an end of a connection to another step or side. Returns the connection's new id.
    @discardableResult
    public func reconnect(_ projectID: String, _ edgeID: String, from: String? = nil, to: String? = nil, fromSide: FlowSide?, toSide: FlowSide?) -> String? {
        guard !isRunning(projectID) else { return nil }
        var id: String?
        update(projectID) { id = $0.reconnect(edgeID, from: from, to: to, fromSide: fromSide, toSide: toSide) }
        return id
    }

    /// Adds an agent to a step. A step that still uses its team's default agent keeps that agent first.
    public func addStepAgent(_ projectID: String, _ stepID: String, _ personID: String) {
        guard !isRunning(projectID), let project = projects.first(where: { $0.id == projectID }),
              let step = project.step(stepID), !step.agentIDs.contains(personID) else { return }
        var list = step.agentIDs
        if list.isEmpty, step.kind != .task, let d = ProjectFlow.agent(for: step, in: projectCompany(project)), d.person.id != personID { list = [d.person.id] }
        list.append(personID)
        updateStep(projectID, stepID) { $0.agentIDs = list; if $0.kind == .task { $0.customRole = nil } }
    }

    public func removeStepAgent(_ projectID: String, _ stepID: String, _ personID: String) {
        guard !isRunning(projectID) else { return }
        updateStep(projectID, stepID) { $0.agentIDs.removeAll { $0 == personID } }
    }

    /// Puts the steps back in rows (layout only).
    public func arrangeSteps(_ projectID: String) {
        update(projectID) { p in
            var steps = p.steps
            ProjectFlow.arrange(&steps)
            p.steps = steps
        }
    }

    public func setEdge(_ projectID: String, _ edgeID: String, condition: EdgeCondition?) {
        guard !isRunning(projectID) else { return }
        update(projectID) { p in
            guard let i = p.edges.firstIndex(where: { $0.id == edgeID }) else { return }
            if let condition { p.edges[i].condition = condition } else { p.edges.remove(at: i) }
        }
    }

    public func setEdgeLabel(_ projectID: String, _ edgeID: String, _ label: String) {
        update(projectID) { p in
            if let i = p.edges.firstIndex(where: { $0.id == edgeID }) { p.edges[i].label = label }
        }
    }

    @discardableResult
    public func insertStep(_ projectID: String, kind: StepKind, on edgeID: String) -> String? {
        guard !isRunning(projectID) else { return nil }
        var id: String?
        update(projectID) { id = $0.insertStep(kind: kind, on: edgeID) }
        return id
    }

    @discardableResult
    public func duplicateStep(_ projectID: String, _ stepID: String) -> String? {
        guard !isRunning(projectID) else { return nil }
        var id: String?
        update(projectID) { id = $0.duplicateStep(stepID) }
        return id
    }

    // Notes are documentation, so they can be edited any time.
    @discardableResult
    public func addNote(_ projectID: String, at point: CGPoint) -> String {
        let note = FlowNote(x: Double(point.x), y: Double(point.y))
        update(projectID) { $0.notes.append(note) }
        return note.id
    }

    public func editNote(_ projectID: String, _ noteID: String, _ change: (inout FlowNote) -> Void) {
        update(projectID) { p in
            if let i = p.notes.firstIndex(where: { $0.id == noteID }) { change(&p.notes[i]) }
        }
    }

    public func removeNote(_ projectID: String, _ noteID: String) {
        update(projectID) { $0.notes.removeAll { $0.id == noteID } }
    }

    /// Back to the standard delivery process (all progress is cleared).
    public func resetProcess(_ projectID: String) {
        guard !isRunning(projectID) else { return }
        update(projectID) { p in
            p.steps = ProjectFlow.defaultSteps(environments: p.environments.map { $0.name })
            p.edges = ProjectFlow.chain(p.steps)
        }
    }

    // MARK: Projects

    public func createProject(name: String, brief: String, pictures: [Data] = [], links: [String] = []) -> Project {
        let base = settings.workspaceURL ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var folder = base.appendingPathComponent(ProjectFlow.slug(name))
        var n = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = base.appendingPathComponent("\(ProjectFlow.slug(name))-\(n)"); n += 1
        }
        let project = Project(name: name, brief: brief, folder: folder.path)
        prepareFolders(project)
        try? brief.write(to: folder.appendingPathComponent("handoff/00-brief.md"), atomically: true, encoding: .utf8)
        for (i, data) in pictures.enumerated() {
            let name = String(format: "example-%02d.png", i + 1)
            try? data.write(to: folder.appendingPathComponent("\(ProjectFlow.examplesFolder)/\(name)"))
        }
        if !links.isEmpty {
            try? links.joined(separator: "\n").write(to: folder.appendingPathComponent(ProjectFlow.linksFile), atomically: true, encoding: .utf8)
        }
        projects.insert(project, at: 0)
        events.publish(.projectUpdated(project))
        return project
    }

    func prepareFolders(_ project: Project) {
        for sub in ProjectFlow.folders {
            try? FileManager.default.createDirectory(at: project.folderURL.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
    }

    public func deleteProject(_ id: String) {
        cancelProject(id)
        projects.removeAll { $0.id == id }
        projectLog[id] = nil
        events.publish(.projectRemoved(id: id))
    }

    public func isRunning(_ id: String) -> Bool { projectTasks[id] != nil }

    public func updateEnvironment(_ projectID: String, _ env: EnvSettings) {
        update(projectID) { p in
            if let i = p.environments.firstIndex(where: { $0.name == env.name }) { p.environments[i] = env } else { p.environments.append(env) }
        }
    }

    func update(_ id: String, _ change: (inout Project) -> Void) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        var p = projects[i]
        change(&p)
        guard p != projects[i] else { return }
        projects[i] = p
        events.publish(.projectUpdated(p))
    }

    func updateStep(_ id: String, _ stepID: String, _ change: (inout FlowStep) -> Void) {
        update(id) { p in if let i = p.steps.firstIndex(where: { $0.id == stepID }) { change(&p.steps[i]) } }
    }

    func log(_ id: String, _ line: String) {
        projectLog[id, default: []].append(line)
        events.publish(.projectLog(projectID: id, line: line))
        if (projectLog[id]?.count ?? 0) > 300 { projectLog[id]?.removeFirst(100) }
    }

    public func cancelProject(_ id: String) {
        projectTasks[id]?.cancel()
    }

    // MARK: Running

    /// Runs the process: every step whose incoming edges are decided, one after another. Stops at the first failure.
    /// Approval gates wait for the user while the rest of the process carries on. `from` re-runs that step and
    /// everything after it; `all` starts over.
    /// Starts or resumes the team: the kickoff if it has not run, then sprints. `from` re-runs the open sprint from
    /// that step; `all` re-runs the open sprint from the start.
    public func startProject(_ id: String, from: String? = nil, all: Bool = false) {
        guard projectTasks[id] == nil, let project = projects.first(where: { $0.id == id }) else { return }
        prepareFolders(project)
        // Start, Resume and "Start sprint" are the user's go-ahead for the next sprint; a gate decision is not.
        let beginNext = [.ready, .paused, .idle].contains(project.team)
        update(id) { p in
            if p.team == .paused || p.team == .idle || p.team == .ready {
                p.team = p.kickoffDone.count == KickoffPart.allCases.count ? .running : .kickoff
                p.pauseReason = ""
            }
            let reset: Set<String> = all ? Set(p.steps.map { $0.id })
                : from.map { p.downstream(of: $0) } ?? Set(p.steps.filter { $0.status != .done && $0.status != .waiting }.map { $0.id })
            for i in p.steps.indices where reset.contains(p.steps[i].id) {
                p.steps[i].status = .pending; p.steps[i].error = ""; p.steps[i].summary = ""; p.steps[i].badVerdict = false
                if all { p.steps[i].round = 0; p.steps[i].feedback = "" }
            }
            if all { for i in p.edges.indices { p.edges[i].rounds = 0 } }
        }
        let task = Task { @MainActor in
            defer { projectTasks[id] = nil; if let p = projects.first(where: { $0.id == id }) { events.publish(.projectUpdated(p)) } }
            await runTeam(id, beginNext: beginNext)
        }
        projectTasks[id] = task
        if let p = projects.first(where: { $0.id == id }) { events.publish(.projectUpdated(p)) }
    }

    /// Only the user can pass a gate. A failed test report needs `anyway: true`.
    public func approveGate(_ projectID: String, _ stepID: String, note: String = "", anyway: Bool = false) {
        guard let p = projects.first(where: { $0.id == projectID }),
              let i = p.steps.firstIndex(where: { $0.id == stepID }), p.steps[i].status == .waiting else { return }
        if gateWarning(p, index: i) != nil && !anyway { return }
        updateStep(projectID, stepID) { $0.status = .done; $0.note = note }
        log(projectID, "✓ \(p.steps[i].title): approved\(note.isEmpty ? "" : " (\(note))").")
        // While paused the approval is recorded; the sprint carries on after Resume.
        if project(projectID)?.team != .paused { startProject(projectID) }
    }

    public func rejectGate(_ projectID: String, _ stepID: String, note: String = "") {
        guard let p = projects.first(where: { $0.id == projectID }), let step = p.steps.first(where: { $0.id == stepID }) else { return }
        updateStep(projectID, stepID) { $0.status = .rejected; $0.note = note }
        log(projectID, "✗ \(step.title): rejected\(note.isEmpty ? "" : " (\(note))").")
        // Rejecting ends the sprint: its tasks go back to the top of the backlog with your note.
        guard project(projectID)?.currentSprint != nil else { return }
        finishSprint(projectID, .returned, reason: "Rejected at \(step.title)" + (note.isEmpty ? "" : ": \(note)"))
        if let stuck = project(projectID)?.stuckTasks, !stuck.isEmpty {
            pauseTeam(projectID, reason: Self.stuckReason(stuck))
        } else if project(projectID)?.team != .paused {
            startProject(projectID)
        }
    }

    /// Puts a rejected gate back to waiting.
    /// Rejecting a gate ends the sprint, so there is nothing to reopen any more.
    public func reopenGate(_ projectID: String, _ stepID: String) {}

    /// Why a gate should not simply be approved: the report before it says FAIL.
    public func gateWarning(_ project: Project, index: Int) -> String? {
        guard let file = project.reportBefore(index),
              let text = try? String(contentsOf: project.folderURL.appendingPathComponent(file), encoding: .utf8) else { return nil }
        return ProjectFlow.verdict(of: text) == .fail ? "\((file as NSString).lastPathComponent) reports a failure." : nil
    }

    func runStep(_ step: FlowStep, projectID id: String) async -> Bool {
        guard let project = projects.first(where: { $0.id == id }) else { return false }
        func fail(_ message: String) -> Bool {
            updateStep(id, step.id) { $0.status = .failed; $0.error = message }
            log(id, "✗ \(step.title): \(message)")
            return false
        }
        let crew = ProjectFlow.agents(for: step, in: company)
        guard let (team, agent) = crew.first else {
            return fail(!step.agentIDs.isEmpty ? "The agent for this step no longer exists. Pick another in the process."
                        : "No agent for this step. Pick one in the step's settings, or add an agent with the \(step.role?.title ?? "right") capability on the Agents page.")
        }
        updateStep(id, step.id) { $0.status = .running; $0.agentName = crew.map { $0.person.name }.joined(separator: ", ") }
        log(id, "▶ \(step.title): \(agent.name) (\(team.name)) started")
        defer { for member in crew { personStatus[member.person.id] = nil } }

        for input in step.inputs where !FileManager.default.fileExists(atPath: project.folderURL.appendingPathComponent(input.file).path) {
            return fail("The input \(input.file) (from \(project.step(input.step)?.title ?? input.step)) does not exist yet. Run that step first, or remove the input.")
        }
        let output = step.outputFile.map { project.folderURL.appendingPathComponent($0) }
        if let output { try? FileManager.default.removeItem(at: output) }
        for o in step.outputs { try? FileManager.default.removeItem(at: project.folderURL.appendingPathComponent(o.path)) }
        let instruction = ProjectFlow.instruction(for: step, project: project)
        let examples = ProjectFlow.exampleFiles(in: project).prefix(ProjectFlow.maxInlineExamples)
            .compactMap { try? Data(contentsOf: project.folderURL.appendingPathComponent($0)) }
        var bad = false
        do {
            var summary = ""
            for (n, member) in crew.enumerated() {
                let person = member.person
                personStatus[person.id] = .working
                var text = instruction
                if n > 0 {
                    log(id, "\u{25B6} \(person.name) (\(member.team.name)) takes over from \(crew[n - 1].person.name)")
                    text += """


                    TEAMMATES WORKED ON THIS STEP BEFORE YOU: \(crew[..<n].map { $0.person.name }.joined(separator: ", ")).
                    Read what they produced (the output file and the other files in the project folder). Do not start over: check it, correct mistakes, fill gaps and improve it, and leave the output file complete and in the required format.
                    """
                }
                summary = try await runAgent(person, instruction: text, directory: project.folderURL, stage: step.id,
                                             policy: project.mode.policy(for: step), images: examples) { [weak self] tool in
                    Task { @MainActor in self?.log(id, "   \(person.firstName): \(tool)") }
                }
                personStatus[person.id] = nil
            }
            if let output, let file = step.outputFile {
                let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
                guard size > 0 else { return fail("\(agent.name) finished but did not write \(file).") }
                let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
                bad = ProjectFlow.verdict(of: text) == .fail
                let failBranch = project.edges.contains { $0.from == step.id && $0.condition == .fail }
                // A failed provision or deploy is broken work: the team stops. A failing review, test or custom check
                // without a branch for it is recorded on the step; the sprint then gives its tasks back.
                if bad && (step.kind == .provision || step.kind == .deploy) && !failBranch {
                    return fail("\(file) reports a failure. Read it, fix the cause and retry.")
                }
            }
            for o in step.outputs {
                let size = (try? FileManager.default.attributesOfItem(atPath: project.folderURL.appendingPathComponent(o.path).path)[.size] as? Int) ?? 0
                guard size > 0 else { return fail("\(agent.name) finished but did not write \(o.path).") }
            }
            if bad, let loop = project.edges.first(where: { $0.loop && $0.from == step.id }) {
                // Send the work back: the target and everything after it (this step included) run again.
                guard loop.rounds < ProjectFlow.maxLoops else {
                    let message = "Still reports problems after \(ProjectFlow.maxLoops) rework rounds."
                    updateStep(id, step.id) { $0.status = .done; $0.summary = summary; $0.badVerdict = true; $0.error = message }
                    log(id, "\u{2717} \(step.title): \(message)")
                    return true
                }
                let feedback = step.outputFile ?? ""
                update(id) { p in
                    guard let e = p.edges.firstIndex(where: { $0.id == loop.id }) else { return }
                    p.edges[e].rounds += 1
                    for i in p.steps.indices where p.downstream(of: loop.to).contains(p.steps[i].id) {
                        p.steps[i].status = .pending; p.steps[i].error = ""; p.steps[i].summary = ""; p.steps[i].badVerdict = false
                        if p.steps[i].id == loop.to { p.steps[i].round = p.edges[e].rounds; p.steps[i].feedback = feedback }
                    }
                }
                let target = project.step(loop.to)?.title ?? loop.to
                log(id, "\u{21BB} \(step.title) found problems: back to \(target) (rework round \(loop.rounds + 1) of \(ProjectFlow.maxLoops)).")
                return true
            }
            updateStep(id, step.id) { $0.status = .done; $0.summary = summary; $0.badVerdict = bad }
            log(id, "✓ \(step.title) done\(step.outputFile.map { ". Written to \($0)" } ?? "")")
            return true
        } catch where Task.isCancelled || error is CancellationError {
            updateStep(id, step.id) { $0.status = .pending }
            log(id, "■ Stopped during \(step.title).")
            return false
        } catch {
            return fail(error.localizedDescription)
        }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension DamsonService {
    /// Makes `isRunning(id)` true without running anything (tests).
    func markRunningForTests(_ id: String) {
        projectTasks[id] = Task { try? await Task.sleep(nanoseconds: 60_000_000_000) }
    }
}
