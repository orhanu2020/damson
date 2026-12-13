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
        p.sprintSize = 3
        let s = p.startSprint()
        XCTAssertEqual(s?.number, 1)
        XCTAssertEqual(s?.taskIDs, ["T-001", "T-002", "T-003"])
        XCTAssertEqual(p.tasks.prefix(3).map(\.state), [.sprint, .sprint, .sprint])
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

    func testSprintSizeClamps() {
        var p = project()
        p.setSprintSize(0); XCTAssertEqual(p.sprintSize, 1)
        p.setSprintSize(99); XCTAssertEqual(p.sprintSize, 10)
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
        p.sprintSize = 2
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
        p.sprintSize = 1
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
        for k in ["tasks", "sprints", "sprintSize", "team", "kickoffDone", "nextTaskNumber", "pauseReason"] { obj[k] = nil }
        let back = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(back.tasks, [])
        XCTAssertEqual(back.sprintSize, 3)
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
}
