import XCTest
@testable import DamsonCore
@testable import DamsonService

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
func sprintProject(_ service: DamsonService, gates: Bool = false, size: Int = 3, team: FakeTeam) -> String {
    service.setupDeliveryTeams()
    let p = service.createProject(name: "Sprints \(UUID().uuidString.prefix(4))", brief: "b")
    if !gates {
        // Take the gates out and join the steps around each one, as a user would in the editor.
        service.update(p.id) { q in
            for gate in q.steps where gate.kind == .approval {
                let ins = q.edges.filter { !$0.loop && $0.to == gate.id }
                let outs = q.edges.filter { !$0.loop && $0.from == gate.id }
                q.removeStep(gate.id)
                for i in ins { for o in outs { q.edges.append(FlowEdge(from: i.from, to: o.to, condition: i.condition)) } }
            }
        }
    }
    service.update(p.id) { $0.sprintSize = size }
    service.agentRunner = team.runner(service, p.id)
    return p.id
}

@MainActor
final class SprintServiceTests: XCTestCase {
    func run(_ service: DamsonService, _ id: String) async {
        while let task = service.projectTasks[id] { await task.value }
    }

    func project(_ service: DamsonService, _ id: String) -> Project { service.projects.first { $0.id == id }! }

    // MARK: Task 4: kickoff and sprints

    func testKickoffThenSprintsUntilBacklogEmpty() async throws {
        let (service, _) = try makeService()
        let team = FakeTeam()
        let id = sprintProject(service, team: team)
        service.startProject(id)
        await run(service, id)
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
        let id = sprintProject(service, size: 1, team: team)
        service.startProject(id)
        await run(service, id)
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
        let id = sprintProject(service, size: 1, team: team)
        service.startProject(id)
        await run(service, id)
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
        let p = project(service, id)
        XCTAssertEqual(p.team, .paused)
        XCTAssertEqual(p.step("deploy-qa")?.status, .failed)
        XCTAssertNotNil(p.currentSprint)
    }
}
