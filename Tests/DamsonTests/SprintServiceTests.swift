import XCTest
@testable import DamsonCore
@testable import DamsonService
@testable import DamsonStore

/// Plays every agent: writes the files a step or kickoff part must leave behind.
@MainActor
final class FakeTeam {
    var calls: [String: Int] = [:]
    var backlog = #"[{"title":"A"},{"title":"B"},{"title":"C"},{"title":"D"}]"#
    /// The verdict a review, test or custom task writes: (step id, call number) -> PASS / FAIL.
    var verdict: (String, Int) -> String = { _, _ in "PASS" }
    var deployStatus = "DEPLOYED"
    /// Called when an agent starts (before it writes anything).
    var during: ((String) -> Void)?

    func runner(_ service: DamsonService, _ projectID: String) -> AgentRunner {
        return { [unowned self] _, _, dir, stage in
            let n = (self.calls[stage] ?? 0) + 1
            self.calls[stage] = n
            self.during?(stage)
            func write(_ path: String, _ text: String) {
                let url = dir.appendingPathComponent(path)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? text.write(to: url, atomically: true, encoding: .utf8)
            }
            switch stage {
            case "kickoff-analysis":
                write("handoff/01-analysis-and-requirements.md", "ok")
                write(ProjectFlow.backlogJSONFile, self.backlog)
            case "kickoff-design":
                write("handoff/02-design.md", "ok")
            default:
                guard let step = service.projects.first(where: { $0.id == projectID })?.step(stage), let file = step.outputFile else { return "?" }
                switch step.kind {
                case .provision: write(file, "ok\nStatus: READY")
                case .deploy: write(file, "ok\nStatus: \(self.deployStatus)")
                default: write(file, "ok\nVerdict: \(self.verdict(stage, n))")
                }
            }
            return "done"
        }
    }
}

@MainActor
func sprintProject(_ service: DamsonService, gates: Bool = false, sprints: Int = 2, team: FakeTeam) -> String {
    service.setupDeliveryTeams()
    let p = service.createProject(name: "Sprints \(UUID().uuidString.prefix(4))", brief: "b")
    if !gates {
        // Take the gates out, as a user would in the editor (removing a step joins the steps around it).
        service.update(p.id) { q in for gate in q.steps where gate.kind == .approval { q.removeStep(gate.id) } }
    }
    service.update(p.id) { $0.plannedSprints = sprints }
    service.agentRunner = team.runner(service, p.id)
    return p.id
}

@MainActor
final class SprintServiceTests: XCTestCase {
    func run(_ service: DamsonService, _ id: String) async {
        while let task = service.projectTasks[id] { await task.value }
    }

    func project(_ service: DamsonService, _ id: String) -> Project { service.projects.first { $0.id == id }! }

    /// Starts the team, then presses "Start sprint" every time it waits for the next one.
    func runAll(_ service: DamsonService, _ id: String) async {
        service.startProject(id)
        await run(service, id)
        while project(service, id).team == .ready {
            service.startProject(id)
            await run(service, id)
        }
    }

    func testTeamWaitsBeforeEachSprint() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        let id = sprintProject(service, team: team)
        service.startProject(id)
        await run(service, id)
        var p = project(service, id)
        XCTAssertEqual(p.kickoffDone, [.analysis, .design])
        XCTAssertEqual(p.team, .ready, "after the kickoff the team waits for sprint 1")
        XCTAssertTrue(p.sprints.isEmpty)
        XCTAssertEqual(p.nextSprintSize, 2, "4 tasks over 2 planned sprints")
        service.addTask(id, title: "E", details: "")
        XCTAssertFalse(service.isRunning(id), "adding a task while waiting does not start anything")
        service.startProject(id)
        await run(service, id)
        p = project(service, id)
        XCTAssertEqual(p.sprints.map(\.taskIDs), [["T-001", "T-002", "T-003"]], "5 tasks over 2 sprints: 3 now")
        XCTAssertEqual(p.team, .ready, "after a sprint the team waits again")
        service.startProject(id)
        await run(service, id)
        p = project(service, id)
        XCTAssertEqual(p.sprints.map(\.taskIDs.count), [3, 2])
        XCTAssertEqual(p.team, .idle)
    }

    // MARK: Task 4: kickoff and sprints

    func testKickoffThenSprintsUntilBacklogEmpty() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        let id = sprintProject(service, team: team)
        await runAll(service, id)
        let p = project(service, id)
        XCTAssertEqual(p.sprints.map(\.number), [1, 2])
        XCTAssertEqual(p.sprints.map(\.result), [.done, .done])
        XCTAssertEqual(p.tasks.map(\.state), [.done, .done, .done, .done])
        XCTAssertEqual(p.team, .idle)
        XCTAssertEqual(p.kickoffDone, [.analysis, .design])
        let archive = p.folderURL.appendingPathComponent(ProjectFlow.sprintArchive(1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.appendingPathComponent("review-report.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: p.folderURL.appendingPathComponent(ProjectFlow.backlogFile).path))
    }

    func testEmptyKickoffBacklogGoesIdle() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam(); team.backlog = "[]"
        let id = sprintProject(service, team: team)
        service.startProject(id)
        await run(service, id)
        let p = project(service, id)
        XCTAssertEqual(p.team, .idle)
        XCTAssertTrue(p.sprints.isEmpty)
        XCTAssertEqual(p.kickoffDone.count, 2)
    }

    func testBadBacklogJSONPausesKickoff() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam(); team.backlog = "nothing"
        let id = sprintProject(service, team: team)
        service.startProject(id)
        await run(service, id)
        let p = project(service, id)
        XCTAssertEqual(p.team, .paused)
        XCTAssertTrue(p.pauseReason.contains("backlog.json"))
        XCTAssertEqual(p.kickoffDone, [], "Resume retries the part that failed")
        XCTAssertNil(team.calls["kickoff-design"])
    }

    func testFailingTestReturnsTasksAndContinues() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        team.backlog = #"[{"title":"A"}]"#
        team.verdict = { stage, n in stage == "test-qa" && n <= 4 ? "FAIL" : "PASS" }
        let id = sprintProject(service, sprints: 1, team: team)
        await runAll(service, id)
        let p = project(service, id)
        XCTAssertEqual(p.sprints.map(\.result), [.returned, .done])
        XCTAssertEqual(p.sprints.map(\.taskIDs), [["T-001"], ["T-001"]])
        XCTAssertTrue(p.sprints[0].reason.hasPrefix(ProjectFlow.sprintArchive(1)))
        XCTAssertEqual(p.task("T-001")?.state, .done)
        XCTAssertEqual(p.team, .idle)
    }

    func testTwiceReturnedPausesTeam() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        team.backlog = #"[{"title":"A"}]"#
        team.verdict = { stage, _ in stage == "test-qa" ? "FAIL" : "PASS" }
        let id = sprintProject(service, sprints: 1, team: team)
        await runAll(service, id)
        let p = project(service, id)
        XCTAssertEqual(p.sprints.map(\.result), [.returned, .returned])
        XCTAssertEqual(p.team, .paused)
        XCTAssertTrue(p.pauseReason.contains("came back twice"))
    }

    func testBrokenDeployPauses() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam(); team.deployStatus = "FAILED"
        let id = sprintProject(service, team: team)
        service.startProject(id)
        await run(service, id)
        service.startProject(id)
        await run(service, id)
        let p = project(service, id)
        XCTAssertEqual(p.team, .paused)
        XCTAssertEqual(p.step("deploy-qa")?.status, .failed)
        XCTAssertNotNil(p.currentSprint)
    }

    // MARK: Task 5: pause, resume, gates, relaunch

    func testPauseFinishesCurrentStepThenStops() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        team.backlog = #"[{"title":"A"}]"#
        let id = sprintProject(service, team: team)
        team.during = { stage in if stage == "build" { service.pauseProject(id) } }
        service.startProject(id)
        await run(service, id)
        service.startProject(id)
        await run(service, id)
        var p = project(service, id)
        XCTAssertEqual(p.step("build")?.status, .done)
        XCTAssertEqual(p.step("review")?.status, .pending)
        XCTAssertEqual(p.team, .paused)
        XCTAssertEqual(p.pauseReason, "Paused by you.")
        team.during = nil
        service.resumeProject(id)
        await run(service, id)
        p = project(service, id)
        XCTAssertEqual(p.sprints.map(\.result), [.done])
        XCTAssertEqual(p.team, .idle)
        XCTAssertEqual(p.pauseReason, "")
        XCTAssertEqual(team.calls["build"], 1)
    }

    func testApproveWhilePausedStaysPaused() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        let id = sprintProject(service, gates: true, team: team)
        service.startProject(id)
        await run(service, id)
        service.startProject(id)
        await run(service, id)
        XCTAssertEqual(project(service, id).step("approval-qa")?.status, .waiting)
        XCTAssertEqual(project(service, id).team, .running)
        service.pauseProject(id)
        service.approveGate(id, "approval-qa")
        let p = project(service, id)
        XCTAssertEqual(p.step("approval-qa")?.status, .done)
        XCTAssertFalse(service.isRunning(id))
        XCTAssertEqual(p.team, .paused)
    }

    func testRejectReturnsSprint() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        let id = sprintProject(service, gates: true, team: team)
        service.startProject(id)
        await run(service, id)
        service.startProject(id)
        await run(service, id)
        service.rejectGate(id, "approval-qa", note: "Use blue")
        await run(service, id)
        XCTAssertEqual(project(service, id).team, .ready)
        service.startProject(id)
        await run(service, id)
        let p = project(service, id)
        XCTAssertEqual(p.sprints.first?.result, .returned)
        XCTAssertTrue(p.sprints.first?.reason.contains("Use blue") == true)
        XCTAssertEqual(p.sprints.count, 2)
        // The returned tasks come first; as the last planned sprint, sprint 2 takes the whole backlog.
        XCTAssertEqual(p.sprints.last?.taskIDs, ["T-001", "T-002", "T-003", "T-004"])
        XCTAssertEqual(p.step("approval-qa")?.status, .waiting, "sprint 2 waits at the same gate")
    }

    func service(in dir: URL) throws -> DamsonService {
        var settings = DamsonSettings()
        settings.workspacePath = dir.appendingPathComponent("work").path
        return DamsonService(engine: DamsonEngine(store: try DamsonStore.inMemory(), settings: settings), settings: settings,
                             projectsFile: dir.appendingPathComponent("projects.json"),
                             companyFile: dir.appendingPathComponent("company.json"), saveSettings: { _ in })
    }

    func testRelaunchPausesRunningProjects() throws {
        let (first, dir) = try makeService()
        let p = first.createProject(name: "R", brief: "b")
        first.update(p.id) { q in
            q.team = .running
            q.addTask(title: "A", details: ""); q.startSprint()
            q.steps[2].status = .running
        }
        let again = try service(in: dir)
        let q = again.projects.first { $0.id == p.id }!
        XCTAssertEqual(q.team, .paused)
        XCTAssertEqual(q.pauseReason, "Damson was restarted while this project was running.")
        XCTAssertEqual(q.steps[2].status, .pending)
        XCTAssertFalse(again.isRunning(p.id))
    }

    func testRelaunchMigratesOldProject() throws {
        let (first, dir) = try makeService()
        let p = first.createProject(name: "Old", brief: "b")
        first.update(p.id) { q in q.steps[0].status = .done }
        let again = try service(in: dir)
        let q = again.projects.first { $0.id == p.id }!
        XCTAssertEqual(q.team, .idle)
        XCTAssertEqual(q.sprints.first?.number, 0)
    }

    // MARK: Task 6: backlog actions

    func testAddTaskWhenIdleMakesNextSprintReady() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam(); team.backlog = "[]"
        let id = sprintProject(service, team: team)
        service.startProject(id)
        await run(service, id)
        XCTAssertEqual(project(service, id).team, .idle)
        let t = service.addTask(id, title: "Later", details: "")
        XCTAssertEqual(t, "T-001")
        XCTAssertFalse(service.isRunning(id))
        XCTAssertEqual(project(service, id).team, .ready)
        service.startProject(id)
        await run(service, id)
        XCTAssertEqual(project(service, id).task("T-001")?.state, .done)
        XCTAssertEqual(project(service, id).team, .idle)
    }

    func testAddTaskWhilePausedDoesNotStart() async throws {
        let (service, _) = try makeService()
        let p = service.createProject(name: "P", brief: "b")
        service.update(p.id) { $0.team = .paused }
        XCTAssertNotNil(service.addTask(p.id, title: "A", details: ""))
        XCTAssertFalse(service.isRunning(p.id))
        XCTAssertNil(service.addTask(p.id, title: " ", details: ""))
        let backlog = try String(contentsOf: p.folderURL.appendingPathComponent(ProjectFlow.backlogFile), encoding: .utf8)
        XCTAssertTrue(backlog.contains("- T-001 A"))
    }

    // MARK: Final review fixes

    func testFailedCheckWithAlwaysEdgeStopsBeforeDeploy() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        team.backlog = #"[{"title":"A"}]"#
        team.verdict = { stage, _ in stage == "review" ? "FAIL" : "PASS" }
        let id = sprintProject(service, sprints: 1, team: team)
        // A user-drawn drawing: review continues "always" and has no rework loop.
        service.update(id) { q in
            q.edges.removeAll { $0.from == "review" && $0.loop }
            for i in q.edges.indices where q.edges[i].from == "review" { q.edges[i].condition = .always }
        }
        team.during = { stage in if stage == "review" && (team.calls["review"] ?? 0) > 1 { team.verdict = { _, _ in "PASS" } } }
        await runAll(service, id)
        let p = project(service, id)
        XCTAssertEqual(p.sprints.first?.result, .returned)
        XCTAssertEqual(team.calls["deploy-qa"], 1, "only sprint 2 deploys; the failed sprint 1 stopped at the review")
        XCTAssertEqual(team.calls["review"], 2)
    }

    func testRejectWhileAStepRunsDoesNotLeaveTeamStuck() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        team.backlog = #"[{"title":"A"}]"#
        let id = sprintProject(service, gates: true, sprints: 1, team: team)
        var rejected = false
        team.during = { stage in
            guard stage == "build", !rejected else { return }
            rejected = true
            // A gate on another branch waits while Development runs; the user rejects it.
            service.updateStep(id, "approval-qa") { $0.status = .waiting }
            service.rejectGate(id, "approval-qa", note: "No")
        }
        service.startProject(id)
        await run(service, id)
        service.startProject(id)
        await run(service, id)
        var p = project(service, id)
        XCTAssertEqual(p.sprints.first?.result, .returned)
        XCTAssertEqual(p.team, .ready, "the team waits for the next sprint instead of showing Running")
        XCTAssertFalse(service.isRunning(id))
        service.startProject(id)
        await run(service, id)
        p = project(service, id)
        XCTAssertEqual(p.sprints.count, 2)
        XCTAssertEqual(p.step("approval-qa")?.status, .waiting, "sprint 2 waits at the gate")
    }
}
