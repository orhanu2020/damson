import XCTest
@testable import DamsonCore

final class SprintTests: XCTestCase {
    func project() -> Project { Project(name: "P", brief: "b", folder: NSTemporaryDirectory()) }

    // MARK: Task 1: backlog and sprints

    func testAddTaskNumbersAndAppends() {
        var p = project()
        let a = p.addTask(title: "A", details: "")
        let b = p.addTask(title: "B", details: "")
        XCTAssertEqual([a, b], ["T-001", "T-002"])
        XCTAssertEqual(p.backlog.map(\.title), ["A", "B"])
        XCTAssertTrue(p.tasks.allSatisfy { $0.origin == .user })
    }

    func testKickoffTasksGoBeforeUserTasks() {
        var p = project()
        p.addTask(title: "U", details: "")
        p.addKickoffTasks([(title: "K1", details: ""), (title: "K2", details: "")])
        XCTAssertEqual(p.backlog.map(\.title), ["K1", "K2", "U"])
        XCTAssertEqual(p.backlog.prefix(2).map(\.id), ["T-002", "T-003"])
        XCTAssertEqual(p.backlog.first?.origin, .kickoff)
    }

    func testOnlyBacklogTasksChange() {
        var p = project()
        for t in ["A", "B", "C", "D"] { p.addTask(title: t, details: "") }
        p.plannedSprints = 2
        let s = p.startSprint()
        XCTAssertEqual(s?.number, 1)
        XCTAssertEqual(s?.taskIDs, ["T-001", "T-002"])
        XCTAssertEqual(p.tasks.prefix(3).map(\.state), [.sprint, .sprint, .backlog])
        let before = p.task("T-001")
        XCTAssertFalse(p.editTask("T-001", title: "X", details: nil))
        XCTAssertFalse(p.moveTask("T-001", toBacklogIndex: 0))
        XCTAssertFalse(p.dropTask("T-001"))
        XCTAssertEqual(p.task("T-001"), before)
        XCTAssertTrue(p.editTask("T-004", title: "D2", details: nil))
        XCTAssertTrue(p.moveTask("T-004", toBacklogIndex: 0))
        XCTAssertTrue(p.dropTask("T-004"))
        XCTAssertEqual(p.task("T-004")?.title, "D2")
    }

    func testDroppedIdsAreNotReused() {
        var p = project()
        p.addTask(title: "A", details: "")
        XCTAssertTrue(p.dropTask("T-001"))
        let b = p.addTask(title: "B", details: "")
        XCTAssertEqual(b, "T-002")
        XCTAssertEqual(p.tasks.count, 2)
        XCTAssertEqual(p.task("T-001")?.state, .dropped)
        XCTAssertEqual(p.backlog.map(\.title), ["B"])
    }

    func testMoveTaskReordersBacklog() {
        var p = project()
        for t in ["A", "B", "C"] { p.addTask(title: t, details: "") }
        XCTAssertTrue(p.moveTask("T-003", toBacklogIndex: 0))
        XCTAssertEqual(p.backlog.map(\.title), ["C", "A", "B"])
        XCTAssertTrue(p.moveTask("T-003", toBacklogIndex: 99))
        XCTAssertEqual(p.backlog.map(\.title), ["A", "B", "C"])
    }

    func testPlannedSprintsClamp() {
        var p = project()
        XCTAssertEqual(p.plannedSprints, 3)
        p.setPlannedSprints(0); XCTAssertEqual(p.plannedSprints, 1)
        p.setPlannedSprints(99); XCTAssertEqual(p.plannedSprints, 50)
    }

    func testSprintSizeSpreadsTheBacklogOverThePlannedSprints() {
        var p = project()
        p.sprints.append(Sprint(number: 0, taskIDs: [], result: .done))   // a migrated project's earlier run does not count
        for i in 1...15 { p.addTask(title: "T\(i)", details: "") }
        p.plannedSprints = 3
        XCTAssertEqual(p.nextSprintSize, 5)
        XCTAssertEqual(p.startSprint()?.taskIDs.count, 5)
        p.endSprint(.done, reason: "")
        p.addTask(title: "Late 1", details: ""); p.addTask(title: "Late 2", details: "")
        XCTAssertEqual(p.nextSprintSize, 6, "12 tasks over the 2 sprints left")
        XCTAssertEqual(p.startSprint()?.taskIDs.count, 6)
        p.endSprint(.returned, reason: "r")                                // a returned sprint used up its turn too
        XCTAssertEqual(p.nextSprintSize, 12, "the last planned sprint takes everything")
        p.startSprint(); p.endSprint(.done, reason: "")
        XCTAssertEqual(p.nextSprintSize, 0)
        p.addTask(title: "After the plan", details: "")
        XCTAssertEqual(p.nextSprintSize, 1, "extra sprints take the whole backlog")
        XCTAssertEqual(p.startSprint()?.number, 4)
    }

    func testStartSprintNeedsBacklogAndNoOpenSprint() {
        var p = project()
        XCTAssertNil(p.startSprint())
        p.addTask(title: "A", details: "")
        XCTAssertEqual(p.startSprint()?.number, 1)
        p.addTask(title: "B", details: "")
        XCTAssertNil(p.startSprint())
    }

    func testEndSprintDone() {
        var p = project()
        p.addTask(title: "A", details: "")
        p.startSprint()
        p.endSprint(.done, reason: "")
        XCTAssertEqual(p.task("T-001")?.state, .done)
        XCTAssertEqual(p.task("T-001")?.sprint, 1)
        XCTAssertEqual(p.sprints.last?.result, .done)
        XCTAssertNotNil(p.sprints.last?.endedAt)
        XCTAssertNil(p.currentSprint)
    }

    func testEndSprintReturnedGoesToTopInOrder() {
        var p = project()
        for t in ["A", "B", "C", "D", "E"] { p.addTask(title: t, details: "") }
        p.plannedSprints = 3
        p.startSprint()
        p.endSprint(.returned, reason: "reports/sprints/sprint-01/qa-test-report.md")
        XCTAssertEqual(p.backlog.map(\.title), ["A", "B", "C", "D", "E"])
        for id in ["T-001", "T-002"] {
            XCTAssertEqual(p.task(id)?.returnedCount, 1)
            XCTAssertEqual(p.task(id)?.returnReason, "reports/sprints/sprint-01/qa-test-report.md")
            XCTAssertEqual(p.task(id)?.history.count, 1)
            XCTAssertTrue(p.task(id)?.history.first?.hasPrefix("Sprint 1: returned") == true)
        }
        XCTAssertEqual(p.sprints.last?.result, .returned)
    }

    func testStuckAfterSecondReturnAndEditResets() {
        var p = project()
        p.addTask(title: "A", details: "")
        p.addTask(title: "B", details: "")
        p.plannedSprints = 2
        p.startSprint(); p.endSprint(.returned, reason: "r1")
        XCTAssertTrue(p.stuckTasks.isEmpty)
        p.startSprint(); p.endSprint(.returned, reason: "r2")
        XCTAssertEqual(p.stuckTasks.map(\.title), ["A"])
        XCTAssertTrue(p.editTask("T-001", title: nil, details: "x"))
        XCTAssertEqual(p.task("T-001")?.returnedCount, 0)
        XCTAssertTrue(p.stuckTasks.isEmpty)
    }

    func testOldProjectDecodesWithDefaults() throws {
        let data = try JSONEncoder().encode(project())
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        for k in ["tasks", "sprints", "plannedSprints", "team", "kickoffDone", "nextTaskNumber", "pauseReason"] { obj[k] = nil }
        let back = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(back.tasks, [])
        XCTAssertEqual(back.plannedSprints, 3)
        XCTAssertEqual(back.team, .notStarted)
        XCTAssertEqual(back.nextTaskNumber, 1)
    }

    func testTaskEncodesDetailsAsDescription() throws {
        var p = project()
        p.addTask(title: "A", details: "about A")
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p.tasks[0])) as! [String: Any]
        XCTAssertEqual(obj["description"] as? String, "about A")
        XCTAssertNil(obj["details"])
    }

    // MARK: Task 2: result, board, migration

    func set(_ p: inout Project, _ id: String, _ status: StepStatus, bad: Bool = false) {
        guard let i = p.steps.firstIndex(where: { $0.id == id }) else { return XCTFail("no step \(id)") }
        p.steps[i].status = status; p.steps[i].badVerdict = bad
    }

    func testColumnsFollowTheDrawing() {
        var p = project()
        XCTAssertEqual(p.sprintColumn, .todo)
        set(&p, "build", .running)
        XCTAssertEqual(p.sprintColumn, .inProgress)
        set(&p, "build", .done); set(&p, "deploy-qa", .running)
        XCTAssertEqual(p.sprintColumn, .testing)
        set(&p, "deploy-qa", .done); set(&p, "approval-uat", .waiting); set(&p, "review", .running)
        XCTAssertEqual(p.sprintColumn, .testing)
        set(&p, "approval-uat", .pending); set(&p, "review", .pending); set(&p, "deploy-qa", .pending)
        XCTAssertEqual(p.sprintColumn, .inProgress, "between steps: the furthest done step")
    }

    func testCustomTaskTakesPredecessorColumn() {
        var p = project()
        var linked = FlowStep(kind: .task, id: "t1"); linked.name = "Linked"
        let loose = FlowStep(kind: .task, id: "t2")
        p.steps += [linked, loose]
        p.edges.append(FlowEdge(from: "test-qa", to: "t1"))
        XCTAssertEqual(p.column(of: p.step("t1")!), .testing)
        XCTAssertEqual(p.column(of: p.step("t2")!), .inProgress)
    }

    func testBoardPlacesEveryTask() {
        var p = project()
        for t in ["A", "B", "C", "D", "E"] { p.addTask(title: t, details: "") }
        p.plannedSprints = 3
        p.startSprint()
        set(&p, "build", .running)
        let b = p.board
        XCTAssertEqual(Set(b.keys), Set(BoardColumn.allCases))
        XCTAssertEqual(b[.backlog], ["T-003", "T-004", "T-005"])
        XCTAssertEqual(b[.inProgress], ["T-001", "T-002"])
        XCTAssertEqual(b[.done], [])
        XCTAssertEqual(b[.todo], [])
        XCTAssertEqual(b[.testing], [])
    }

    func testBoardDoneNewestSprintFirst() {
        var p = project()
        for t in ["A", "B"] { p.addTask(title: t, details: "") }
        p.plannedSprints = 2
        p.startSprint(); p.endSprint(.done, reason: "")
        p.startSprint(); p.endSprint(.done, reason: "")
        XCTAssertEqual(p.board[.done], ["T-002", "T-001"])
    }

    func testOutcomeReturnedOnBadReviewTestTaskOrRejectedGate() {
        func finished() -> Project {
            var p = project()
            p.steps.append(FlowStep(kind: .task, id: "t1"))
            for i in p.steps.indices { p.steps[i].status = .done }
            return p
        }
        XCTAssertEqual(finished().sprintOutcome, .done)
        for (id, status) in [("review", StepStatus.done), ("test-qa", .done), ("t1", .done)] {
            var p = finished(); set(&p, id, status, bad: true)
            XCTAssertEqual(p.sprintOutcome, .returned, id)
            XCTAssertEqual(p.qualityReport, p.step(id)?.outputFile)
        }
        var rejected = finished(); set(&rejected, "approval-qa", .rejected)
        XCTAssertEqual(rejected.sprintOutcome, .returned)
        var deploy = finished(); set(&deploy, "deploy-qa", .done, bad: false)
        XCTAssertEqual(deploy.sprintOutcome, .done)
    }

    func testMigrationMakesSprintZero() {
        var p = project()
        set(&p, "requirements", .done)
        p.migrateToSprints(analysisFileExists: false)
        XCTAssertEqual(p.team, .idle)
        XCTAssertEqual(p.sprints.first?.number, 0)
        XCTAssertEqual(p.sprints.first?.result, .done)
        XCTAssertEqual(p.kickoffDone.count, 2)
        var fresh = project()
        fresh.migrateToSprints(analysisFileExists: false)
        XCTAssertEqual(fresh.team, .notStarted)
        XCTAssertTrue(fresh.sprints.isEmpty)
        var byFile = project()
        byFile.migrateToSprints(analysisFileExists: true)
        XCTAssertEqual(byFile.team, .idle)
    }

    // MARK: Task 3: instructions and files

    func testParseBacklogAcceptsFencedJSON() {
        let items = ProjectFlow.parseBacklog("Here:\n```json\n[{\"title\":\"A\",\"description\":\"d\"}]\n```")
        XCTAssertEqual(items?.map(\.title), ["A"])
        XCTAssertEqual(items?.map(\.details), ["d"])
    }

    func testParseBacklogRejectsProse() {
        XCTAssertNil(ProjectFlow.parseBacklog("no tasks today"))
        XCTAssertEqual(ProjectFlow.parseBacklog("[]")?.count, 0)
        let items = ProjectFlow.parseBacklog("[{\"title\":\" \"},{\"title\":\"B\"}]")
        XCTAssertEqual(items?.map(\.title), ["B"])
        XCTAssertEqual(items?.map(\.details), [""])
    }

    func testSprintBlockOnlyWhenSprintOpen() {
        var p = project()
        p.addTask(title: "A", details: "")
        let build = p.step("build")!
        XCTAssertFalse(ProjectFlow.instruction(for: build, project: p).contains("SPRINT"))
        p.startSprint()
        let text = ProjectFlow.instruction(for: build, project: p)
        XCTAssertTrue(text.contains("SPRINT 1"))
        XCTAssertTrue(text.contains("list the task ids done"))
        XCTAssertTrue(ProjectFlow.instruction(for: p.step("requirements")!, project: p).contains("REQ-014 (T-007)"))
        XCTAssertTrue(ProjectFlow.instruction(for: p.step("test-qa")!, project: p).contains("regression"))
        XCTAssertEqual(ProjectFlow.instruction(for: p.step("approval-qa")!, project: p), "")
    }

    func testSprintMarkdownShowsReturnReason() {
        var p = project()
        p.addTask(title: "A", details: "about A")
        p.startSprint(); p.endSprint(.returned, reason: "reports/sprints/sprint-01/qa-test-report.md")
        p.startSprint()
        let md = ProjectFlow.sprintMarkdown(p)
        XCTAssertTrue(md.contains("# Sprint 2"))
        XCTAssertTrue(md.contains("## T-001 A"))
        XCTAssertTrue(md.contains("about A"))
        XCTAssertTrue(md.contains("Returned before: reports/sprints/sprint-01/qa-test-report.md"))
        let backlog = ProjectFlow.backlogMarkdown(p)
        XCTAssertTrue(backlog.contains("## In this sprint"))
        XCTAssertTrue(backlog.contains("- T-001 A"))
    }

    func testKickoffInstructionNamesBacklogJSON() {
        let p = project()
        XCTAssertTrue(ProjectFlow.kickoffInstruction(.analysis, project: p).contains("handoff/backlog.json"))
        XCTAssertTrue(ProjectFlow.kickoffInstruction(.design, project: p).contains("handoff/02-design.md"))
        XCTAssertEqual(ProjectFlow.kickoffOutputs(.analysis), ["handoff/01-analysis-and-requirements.md", "handoff/backlog.json"])
        XCTAssertEqual(ProjectFlow.kickoffStep(.design).kind, .design)
        XCTAssertEqual(ProjectFlow.kickoffStep(.analysis).id, "kickoff-analysis")
        XCTAssertEqual(ProjectFlow.sprintArchive(3), "reports/sprints/sprint-03")
    }
}
