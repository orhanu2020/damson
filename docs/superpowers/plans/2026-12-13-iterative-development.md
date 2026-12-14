# Iterative Development Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every Damson project gets a backlog, a one-time kickoff, sprints that run the project's drawing on their own, Pause/Resume, and read-only Board and Backlog tabs.

**Architecture:** Tasks, sprints and the team state are stored on `Project` (DamsonCore) with pure, unit-tested functions for picking a sprint, judging its result and placing cards on the board. DamsonService wraps the existing step loop in a team loop (kickoff → sprint → next sprint) and gets a test seam for running agents. DamsonServer adds backlog and pause/resume routes and board data on `ProjectView`; the web UI adds two tabs.

**Tech Stack:** Swift 6 package (XCTest, Hummingbird 2), React 18 + TypeScript + Vite + Zustand.

**Spec:** `docs/superpowers/specs/2026-12-13-iterative-development-design.md`

## Global Constraints

- Task ids are `T-001`, `T-002`, … per project, never reused (dropped tasks keep their id).
- Sprint size: per project, default 3, clamped to 1…10.
- A task returned **twice** (lifetime count, reset when the user edits the task) pauses the team after that sprint instead of starting the next one.
- Rework rounds stay `ProjectFlow.maxLoops` (3).
- Files: `handoff/backlog.json` (kickoff output, written by the agent), `handoff/backlog.md` and `handoff/sprint.md` (written by Damson), sprint archive `reports/sprints/sprint-NN/` (two digits, `sprint-03`).
- New tasks always go to the bottom of the backlog; kickoff tasks go before any user tasks; returned tasks go to the top in their sprint order.
- Only tasks in state `backlog` can be edited, moved or deleted; anything else answers 409 "Only tasks in the backlog can be changed."
- Backlog edits are allowed while the project runs; process edits stay blocked as today.
- After a relaunch, a project that was in Kickoff or Running comes back Paused with pause reason "Damson was restarted while this project was running." Agents never start by themselves.
- Same server security as today: bearer token, Host/Origin checks, 127.0.0.1 only.
- Commit only when the user asks (user rule); the Commit steps below are checkpoints to run when the user has said to commit.

## Review Focus

1. **The kickoff agent wraps `backlog.json` in a ```json fence or adds prose around it** → Damson still reads the list; a file with no JSON array fails the kickoff with "handoff/backlog.json is missing or is not a JSON list of tasks." (Task 2 test `testParseBacklogAcceptsFencedJSON`, `testParseBacklogRejectsProse`.)
2. **The user edits or deletes a task that a sprint already picked** → 409, task unchanged. (Task 1 test `testOnlyBacklogTasksChange`, Task 6 test `testEditingSprintTaskIs409`.)
3. **Damson quits mid-sprint** → on next launch the project is Paused, the running step is pending, nothing runs. (Task 5 test `testRelaunchPausesRunningProjects`.)
4. **The user approves a gate while paused** → approval recorded, team stays paused until Resume. (Task 5 test `testApproveWhilePausedStaysPaused`.)
5. **Kickoff produces an empty task list** → kickoff completes, team goes Idle, adding a task starts sprint 1. (Task 4 test `testEmptyKickoffBacklogGoesIdle`.)

---

## File Structure

- Create `Sources/DamsonCore/Sprints.swift` — `BacklogTask`, `Sprint`, `SprintResult`, `TeamState`, `KickoffPart`, `BoardColumn`, backlog operations, sprint picking/ending, board placement, migration helper.
- Create `Sources/DamsonCore/SprintInstructions.swift` — kickoff instructions, the sprint block, `backlog.json` parsing, `backlog.md` / `sprint.md` text.
- Modify `Sources/DamsonCore/Projects.swift` — new `Project` fields and decoding; sprint wording in `baseInstruction`; sprint block in `instruction(for:project:)`.
- Create `Sources/DamsonService/DamsonService+Sprints.swift` — team loop, kickoff, sprint start/end, archive, pause/resume, backlog methods, relaunch handling.
- Modify `Sources/DamsonService/DamsonService+Projects.swift` — `startProject` delegates to the team loop; `runStep` uses the agent seam and the new verdict rules; gates.
- Modify `Sources/DamsonService/DamsonService.swift` — `agentRunner` seam; relaunch handling after load.
- Modify `Sources/DamsonServer/Routes+Projects.swift`, `Sources/DamsonServer/DTO.swift` — routes and view fields.
- Modify `Sources/DamsonUI/AppModel.swift` — notification when a team pauses on its own.
- Create `web/src/pages/projects/Board.tsx`, `web/src/pages/projects/Backlog.tsx`, `web/src/pages/projects/sprints.css`; modify `web/src/types.ts`, `web/src/pages/projects/ProjectPage.tsx`.
- Tests: create `Tests/DamsonTests/SprintTests.swift` (Core), `Tests/DamsonTests/SprintServiceTests.swift` (Service + Server).

---

### Task 1: Sprint model and backlog operations (Core)

**Files:**
- Create: `Sources/DamsonCore/Sprints.swift`
- Modify: `Sources/DamsonCore/Projects.swift` (Project fields, CodingKeys, decoder)
- Test: `Tests/DamsonTests/SprintTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct BacklogTask: Codable, Identifiable, Equatable, Sendable {
      public enum Origin: String, Codable, Sendable { case kickoff, user }
      public enum State: String, Codable, Sendable { case backlog, sprint, done, dropped }
      public var id: String; public var title: String
      public var details: String            // JSON key "description"
      public var origin: Origin; public var state: State
      public var sprint: Int?               // last sprint it was in
      public var returnedCount: Int = 0
      public var returnReason: String = ""  // report path or the user's note; "" = none
      public var history: [String] = []     // "Sprint 2: returned (reports/sprints/sprint-02/qa-test-report.md)"
  }
  public enum SprintResult: String, Codable, Sendable { case done, returned }
  public struct Sprint: Codable, Equatable, Sendable {
      public var number: Int; public var taskIDs: [String]
      public var result: SprintResult?      // nil while it runs
      public var reason: String = ""; public var startedAt: Date; public var endedAt: Date?
  }
  public enum TeamState: String, Codable, Sendable { case notStarted, kickoff, running, paused, idle }
  public enum KickoffPart: String, Codable, Sendable, CaseIterable { case analysis, design }
  public enum BoardColumn: String, Codable, Sendable, CaseIterable { case backlog, todo, inProgress, testing, done }

  // New Project fields (all with defaults, decoded with decodeIfPresent):
  public var tasks: [BacklogTask] = []      // array order is backlog order
  public var sprints: [Sprint] = []
  public var sprintSize: Int = 3
  public var team: TeamState = .notStarted
  public var kickoffDone: [KickoffPart] = []
  public var nextTaskNumber: Int = 1
  public var pauseReason: String = ""

  extension Project {
      public var backlog: [BacklogTask]                      // state == .backlog, in order
      public var currentSprint: Sprint?                       // last sprint with result == nil
      public func task(_ id: String) -> BacklogTask?
      @discardableResult public mutating func addTask(title: String, details: String, origin: BacklogTask.Origin = .user) -> String
      public mutating func addKickoffTasks(_ items: [(title: String, details: String)])   // before the first user task
      public mutating func editTask(_ id: String, title: String?, details: String?) -> Bool   // resets returnedCount
      public mutating func moveTask(_ id: String, toBacklogIndex index: Int) -> Bool
      public mutating func dropTask(_ id: String) -> Bool
      public mutating func setSprintSize(_ n: Int)            // clamps 1...10
      public mutating func startSprint(now: Date = Date()) -> Sprint?   // nil if backlog empty or a sprint is open
      public mutating func endSprint(_ result: SprintResult, reason: String, now: Date = Date())
      public var stuckTasks: [BacklogTask]                    // tasks of the last ended sprint with returnedCount >= 2
  }
  ```

- [ ] **Step 1: Write the failing tests** in `SprintTests.swift` (helper `func project() -> Project { Project(name: "P", brief: "b", folder: NSTemporaryDirectory()) }`):
  - `testAddTaskNumbersAndAppends`: add "A", "B" → ids `["T-001","T-002"]`, `backlog.map(\.title) == ["A","B"]`, both `.user`.
  - `testKickoffTasksGoBeforeUserTasks`: add user "U", then `addKickoffTasks([("K1",""),("K2","")])` → backlog titles `["K1","K2","U"]`, ids of K1/K2 are `T-002`/`T-003`.
  - `testOnlyBacklogTasksChange`: add 4 tasks, `sprintSize = 3`, `startSprint()` → first 3 are `.sprint`, sprint number 1, `taskIDs` are the first three; `editTask("T-001", …)`, `moveTask("T-001", …)`, `dropTask("T-001")` all return false and leave the task unchanged; the same calls on `T-004` return true.
  - `testDroppedIdsAreNotReused`: add A, drop it, add B → B is `T-002`; `tasks.count == 2`, A is `.dropped`.
  - `testSprintSizeClamps`: `setSprintSize(0)` → 1; `setSprintSize(99)` → 10.
  - `testStartSprintNeedsBacklogAndNoOpenSprint`: empty backlog → nil; with 1 task → sprint 1; calling again → nil (one is open).
  - `testEndSprintDone`: start, `endSprint(.done, reason: "")` → tasks `.done`, `sprint == 1`, sprint has `result == .done`, `endedAt != nil`, `currentSprint == nil`.
  - `testEndSprintReturnedGoesToTopInOrder`: tasks A,B,C,D,E with size 2; start (A,B); `endSprint(.returned, reason: "reports/sprints/sprint-01/qa-test-report.md")` → backlog titles `["A","B","C","D","E"]`, A and B have `returnedCount == 1`, `returnReason` set, one history line each starting `"Sprint 1: returned"`.
  - `testStuckAfterSecondReturnAndEditResets`: return A twice (two sprints) → `stuckTasks.map(\.title) == ["A"]`; `editTask(A.id, title: nil, details: "x")` → `returnedCount == 0`, `stuckTasks` empty.
  - `testOldProjectDecodesWithDefaults`: decode a `Project` JSON without the new keys → `tasks == []`, `sprintSize == 3`, `team == .notStarted`.
  - `testTaskEncodesDetailsAsDescription`: encode a task → JSON has key `"description"`, not `"details"`.

- [ ] **Step 2: Run** `swift test --filter SprintTests` — Expected: compile failure (types not defined).

- [ ] **Step 3: Implement** the types and functions above in `Sprints.swift`; add the fields to `Project`'s `CodingKeys` and decoder in `Projects.swift` (`decodeIfPresent … ?? default`). Ids: `String(format: "T-%03d", nextTaskNumber)`, then increment. `startSprint` takes the first `sprintSize` backlog tasks, number = `(sprints.map(\.number).max() ?? 0) + 1`. `endSprint(.returned)` removes the sprint's tasks from their positions and re-inserts them before the first remaining backlog task, in `taskIDs` order.

- [ ] **Step 4: Run** `swift test --filter SprintTests` — Expected: all pass.

- [ ] **Step 5: Commit** `git add Sources/DamsonCore/Sprints.swift Sources/DamsonCore/Projects.swift Tests/DamsonTests/SprintTests.swift && git commit -m "Core: backlog tasks, sprints and team state on projects"`

---

### Task 2: Sprint result, board placement, migration (Core)

**Files:**
- Modify: `Sources/DamsonCore/Sprints.swift`
- Test: `Tests/DamsonTests/SprintTests.swift`

**Interfaces:**
- Consumes: Task 1 types.
- Produces:
  ```swift
  extension StepKind { public var boardColumn: BoardColumn? }  // requirements/design/build/review → .inProgress; approval/provision/deploy/test → .testing; task → nil
  extension Project {
      public func column(of step: FlowStep) -> BoardColumn      // task: closest predecessor over non-loop edges, else .inProgress
      public var activeSteps: [FlowStep]                        // status .running or .waiting
      public var sprintColumn: BoardColumn                       // see rule below
      public var board: [BoardColumn: [String]]                  // task ids per column, every column present
      public var sprintOutcome: SprintResult                     // see rule below
      public var qualityReport: String?                          // output file of the first done step with badVerdict (review/test/task)
      public mutating func migrateToSprints(analysisFileExists: Bool)   // only when team == .notStarted and sprints.isEmpty
  }
  ```
  Rules (spec 5.3, 5.6, 5.8):
  - `sprintColumn`: if `activeSteps` non-empty → the furthest of their columns (`.testing` beats `.inProgress`); else if any step is `.done` → furthest column of done steps; else `.todo`.
  - `board`: backlog tasks → `.backlog`; current sprint's tasks → `sprintColumn`; `.done` tasks → `.done`, newest sprint first; dropped tasks nowhere.
  - `sprintOutcome`: `.returned` if any step of kind review, test or task is `.done` with `badVerdict == true`, or any approval is `.rejected`; else `.done`.
  - `migrateToSprints`: if `steps` contains a `.requirements` step with status `.done`, or `analysisFileExists` → `team = .idle`, `kickoffDone = KickoffPart.allCases`, `sprints = [Sprint(number: 0, taskIDs: [], result: .done, reason: "Earlier run", startedAt: createdAt, endedAt: createdAt)]`. Otherwise unchanged.

- [ ] **Step 1: Write the failing tests:**
  - `testColumnsFollowTheDrawing`: default project (`Project(...)` has the standard drawing); all pending → `sprintColumn == .todo`; set `build` running → `.inProgress`; set `build` done and `deploy-qa` running → `.testing`; set `approval-uat` waiting and `review` running → `.testing`.
  - `testCustomTaskTakesPredecessorColumn`: add a `.task` step with an edge from `test-qa` → its column `.testing`; a `.task` step with no incoming edge → `.inProgress`.
  - `testBoardPlacesEveryTask`: 5 tasks, size 2, start sprint, `build` running, end nothing → `board[.backlog]` = last 3 ids, `board[.inProgress]` = first 2, `board[.done] == []`, `board[.todo] == []`, `board[.testing] == []`.
  - `testOutcomeReturnedOnBadReviewTestTaskOrRejectedGate`: four sub-cases each with one step set (`review` done+badVerdict; `test-qa` done+badVerdict; a task step done+badVerdict; `approval-qa` rejected) → `.returned`; a `deploy-qa` done with badVerdict false and others done → `.done`.
  - `testMigrationMakesSprintZero`: requirements step done → after `migrateToSprints(analysisFileExists: false)`: `team == .idle`, `sprints.first?.number == 0`, `kickoffDone.count == 2`; a fresh project with `analysisFileExists: false` → still `.notStarted`.

- [ ] **Step 2: Run** `swift test --filter SprintTests` — Expected: compile failure.
- [ ] **Step 3: Implement** the functions above in `Sprints.swift`.
- [ ] **Step 4: Run** `swift test --filter SprintTests` — Expected: all pass.
- [ ] **Step 5: Commit** `git commit -am "Core: sprint result, board columns and migration of older projects"`

---

### Task 3: Sprint and kickoff instructions (Core)

**Files:**
- Create: `Sources/DamsonCore/SprintInstructions.swift`
- Modify: `Sources/DamsonCore/Projects.swift` (`instruction(for:project:)`, `baseInstruction`)
- Test: `Tests/DamsonTests/SprintTests.swift`

**Interfaces:**
- Consumes: Task 1–2.
- Produces:
  ```swift
  extension ProjectFlow {
      public static let backlogJSONFile = "handoff/backlog.json"
      public static let backlogFile = "handoff/backlog.md"
      public static let sprintFile = "handoff/sprint.md"
      public static func sprintArchive(_ number: Int) -> String          // "reports/sprints/sprint-03"
      public static func kickoffStep(_ part: KickoffPart) -> FlowStep    // kind .requirements / .design, id "kickoff-analysis" / "kickoff-design"
      public static func kickoffInstruction(_ part: KickoffPart, project: Project) -> String
      public static func kickoffOutputs(_ part: KickoffPart) -> [String] // analysis: [01-analysis…, backlog.json]; design: [02-design.md]
      public static func parseBacklog(_ text: String) -> [(title: String, details: String)]?  // nil = no JSON array found
      public static func backlogMarkdown(_ project: Project) -> String
      public static func sprintMarkdown(_ project: Project) -> String    // for currentSprint; "" if none
      static func sprintBlock(_ project: Project) -> String              // "" if no current sprint
  }
  ```
- Copy the spec fixes (5.2, 5.3):
  - Kickoff analysis: reads `handoff/00-brief.md` and examples; writes `handoff/01-analysis-and-requirements.md` for the whole product (same sections as today's Requirements step) and `handoff/backlog.json`: a JSON array of `{"title": …, "description": …}`, ordered most important first, each small enough for one sprint, the first few giving a working minimal product.
  - Kickoff design: writes `handoff/02-design.md` for the whole product: architecture, stack, data model, main screens.
  - Sprint block (after the project header in every step except approvals): `SPRINT <n>. The scope of this sprint is only the tasks in handoff/sprint.md (the whole backlog is in handoff/backlog.md, for context only). The product built in earlier sprints is in app/ and must keep working. Update the shared documents; do not rewrite them from scratch.`
  - Per kind, appended when a sprint is open: Requirements — `Add or update the requirements for this sprint's tasks in handoff/01-analysis-and-requirements.md; tag each new REQ with its task id (for example "REQ-014 (T-007)"); do not delete earlier requirements.` Design — `Extend handoff/02-design.md for this sprint's tasks.` Development — `Implement this sprint's tasks on top of the existing app. In the build notice, list the task ids done.` Code review and Test — `Check this sprint's tasks, and check that earlier features still work (regression).`
  - `sprint.md`: `# Sprint <n>` then per task `## T-00x <title>`, its description, and for returned tasks `Returned before: <reason>. Read it and fix what it reports.`
  - `backlog.md`: `# Backlog` with sections `## In this sprint`, `## Next`, `## Done` listing `- T-00x <title>`.

- [ ] **Step 1: Write the failing tests:**
  - `testParseBacklogAcceptsFencedJSON`: "Here:\n```json\n[{\"title\":\"A\",\"description\":\"d\"}]\n```" → `[("A","d")]`.
  - `testParseBacklogRejectsProse`: "no tasks today" → nil; "[]" → `[]`; entries without a non-empty title are skipped.
  - `testSprintBlockOnlyWhenSprintOpen`: no sprint → instruction for `build` does not contain "SPRINT"; after `startSprint()` → contains "SPRINT 1" and "list the task ids done"; approval step → instruction is "".
  - `testSprintMarkdownShowsReturnReason`: return a task once, start sprint 2 → `sprintMarkdown` contains "# Sprint 2", the task id and "Returned before:".
  - `testKickoffInstructionNamesBacklogJSON`: `kickoffInstruction(.analysis, …)` contains "handoff/backlog.json".
- [ ] **Step 2: Run** `swift test --filter SprintTests` — Expected: compile failure.
- [ ] **Step 3: Implement.** `parseBacklog`: take the substring from the first `[` to the last `]`, decode `[{title, description?}]` with `JSONDecoder`; nil on failure. Insert `sprintBlock` right after `header(project)` in `baseInstruction`, and append the per-kind sentence there.
- [ ] **Step 4: Run** `swift test` — Expected: all pass (existing instruction tests too).
- [ ] **Step 5: Commit** `git commit -am "Core: kickoff and sprint instructions, backlog and sprint files"`

---

### Task 4: Team loop: kickoff and sprints (Service)

**Files:**
- Create: `Sources/DamsonService/DamsonService+Sprints.swift`
- Modify: `Sources/DamsonService/DamsonService.swift` (seam), `Sources/DamsonService/DamsonService+Projects.swift` (`startProject`, `runStep`)
- Test: `Tests/DamsonTests/SprintServiceTests.swift`

**Interfaces:**
- Consumes: Tasks 1–3.
- Produces:
  ```swift
  public typealias AgentRunner = @MainActor (_ person: Person, _ instruction: String, _ directory: URL, _ stage: String) async throws -> String
  // DamsonService:
  public var agentRunner: AgentRunner?          // tests only; nil = engine.runTask
  func runAgent(_ person: Person, instruction: String, directory: URL, stage: String, policy: TaskPolicy, images: [Data], onTool: @escaping (String) -> Void) async throws -> String
  public func startProject(_ id: String, from: String? = nil, all: Bool = false)   // same signature, now runs the team loop
  func runTeam(_ id: String) async             // the loop below
  func runKickoffPart(_ part: KickoffPart, projectID: String) async -> Bool
  func beginSprint(_ id: String) -> Bool       // startSprint + reset steps (as `all`) + write sprint.md and backlog.md
  func finishSprint(_ id: String, _ result: SprintResult, reason: String)  // endSprint + archive + backlog.md + log
  func archiveSprint(_ id: String, number: Int, since: Date) -> [String]   // copies reports/* and deploy/* modified since `since` (excluding reports/sprints) into sprintArchive(number); returns archived relative paths
  func pauseTeam(_ id: String, reason: String) // team = .paused, pauseReason = reason, log "⏸ Paused: <reason>"
  func writeBacklogFiles(_ id: String)          // writes backlog.md (and sprint.md when a sprint is open)
  ```
- Team loop (`runTeam`), one `Task` in `projectTasks[id]` as today:
  1. If `team == .notStarted` set `.kickoff`. While kickoff parts are missing: stop if `team == .paused`, else run the next part (`runKickoffPart`); failure → `pauseTeam(reason: <error>)`, stop. After analysis: `parseBacklog` of `handoff/backlog.json`; nil → fail with "handoff/backlog.json is missing or is not a JSON list of tasks."; else `addKickoffTasks`. When both done → `team = .running`.
  2. If no `currentSprint`: `beginSprint`; if it returns false → `team = .idle`, log "Idle: the backlog is empty.", stop.
  3. Run the drawing with today's inner loop (skips, gates set `.waiting`, `runStep`). Before each step: if `team == .paused` stop. `runStep` false → `pauseTeam(reason: step.error)`, stop.
  4. No ready step: if a gate is `.waiting` → stop (team stays `.running`; approving restarts). If the drawing `isFinished` → `finishSprint(sprintOutcome, reason: qualityReport archived path or "")`; if result is `.returned` and `stuckTasks` non-empty → `pauseTeam(reason: "T-00x came back twice. Change it, delete it or press Resume to try once more.")` and stop; else go to 2.
  `runKickoffPart` uses `ProjectFlow.agents(for: kickoffStep(part), in: company)`, the project mode policy for that synthetic step, the example images, and checks every `kickoffOutputs` file is non-empty (else fails with "<agent> finished but did not write <file>."). Kickoff log lines: "▶ Kickoff: analysis and backlog" / "▶ Kickoff: high-level design".
  `runStep` changes: call `runAgent` instead of `engine.runTask`; a FAIL verdict on review, test or task never calls `fail(...)` any more: with a loop edge under `maxLoops` it loops as today; otherwise the step becomes `.done` with `badVerdict = true` (error text: "Still reports problems after 3 rework rounds." when loops were exhausted). Provision/deploy FAIL still `fail(...)`.
  `startProject(from:)` / `all:` reset steps of the current sprint as today and then run the team loop; with `team` paused or idle they set `.running` first.

- [ ] **Step 1: Write the failing tests** with a stub runner. Helper in `SprintServiceTests.swift`:
  `func fakeRunner(service:, projectID:, backlog: String = …, verdict: (String, Int) -> String = { _, _ in "PASS" }) -> AgentRunner` — counts calls per `stage` (step id or kickoff id) and writes the known outputs relative to `directory`: for `kickoff-analysis` → `handoff/01-analysis-and-requirements.md` ("ok") and `handoff/backlog.json` (`[{"title":"A"},{"title":"B"},{"title":"C"},{"title":"D"}]`, overridable); `kickoff-design` → `handoff/02-design.md`; for a drawing step → its `outputFile` from the project (looked up by id) with text `"ok\nVerdict: \(verdict(stage, callNumber))\nStatus: DEPLOYED"`; for provision `Status: READY`. Tests use a project whose drawing has no approval gates (remove `.approval` steps with `removeStep`) and a company with agents for every role (`setupDeliveryTeams()`).
  Wait for the run with `await service.projectTasks[id]?.value`.
  - `testKickoffThenSprintsUntilBacklogEmpty`: sprint size 3, 4 kickoff tasks → after run: `sprints.map(\.number) == [1, 2]`, all 4 tasks `.done`, `team == .idle`, `reports/sprints/sprint-01/` exists and contains `review-report.md`.
  - `testEmptyKickoffBacklogGoesIdle`: backlog.json `[]` → `team == .idle`, `sprints == []`, `kickoffDone.count == 2` (adding a task afterwards is tested in Task 6).
  - `testBadBacklogJSONPausesKickoff`: backlog.json "nothing" → `team == .paused`, `pauseReason` contains "backlog.json", `kickoffDone == [.analysis]`.
  - `testFailingTestReturnsTasksAndContinues`: `test-qa` answers FAIL for its first 4 calls (first try + 3 rework rounds), PASS after → sprint 1 `.returned`, sprint 2 picks the same task ids first, its tasks end `.done`.
  - `testTwiceReturnedPausesTeam`: `test-qa` always FAIL, 1 task, size 1 → after run `sprints.count == 2`, both `.returned`, `team == .paused`, `pauseReason` contains "came back twice".
  - `testBrokenDeployPauses`: deploy stub writes `Status: FAILED` → `team == .paused`, the deploy step `.failed`, current sprint still open (`result == nil`).
- [ ] **Step 2: Run** `swift test --filter SprintServiceTests` — Expected: compile failure.
- [ ] **Step 3: Implement** as described.
- [ ] **Step 4: Run** `swift test` — Expected: all pass. Existing tests that expected a failing review to stop the run must now expect a returned sprint; update them in place.
- [ ] **Step 5: Commit** `git commit -am "Service: kickoff, sprints that run on their own, returned and stuck tasks"`

---

### Task 5: Pause, resume, gates and relaunch (Service)

**Files:**
- Modify: `Sources/DamsonService/DamsonService+Sprints.swift`, `Sources/DamsonService/DamsonService+Projects.swift` (`approveGate`, `rejectGate`, `reopenGate`), `Sources/DamsonService/DamsonService.swift` (after load)
- Test: `Tests/DamsonTests/SprintServiceTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public func pauseProject(_ id: String)    // team = .paused, pauseReason = "Paused by you."; the running step finishes, then the loop stops
  public func resumeProject(_ id: String)   // pauseReason = ""; team = kickoff if kickoff incomplete else .running; startProject(id)
  func pauseAfterRelaunch()                 // called once after projects load
  ```
- Gates: `approveGate` marks the gate done and calls `startProject` only when `team != .paused`. `rejectGate` sets `.rejected`, then `finishSprint(id, .returned, reason: "Rejected at <gate title>: <note>")` and, unless stuck tasks pause the team, `startProject(id)`. `reopenGate` becomes a no-op (rejecting already ended the sprint); the route stays and returns the view; the web UI stops showing Reopen.
- `pauseAfterRelaunch`: for every project with `team == .kickoff || team == .running` → `team = .paused`, `pauseReason = "Damson was restarted while this project was running."`, running steps → `.pending`.
- Migration: in the same after-load hook, call `migrateToSprints(analysisFileExists:)` for each project (checks the file on disk).

- [ ] **Step 1: Write the failing tests:**
  - `testPauseFinishesCurrentStepThenStops`: stub runner that calls `service.pauseProject(id)` while running `build` → after run: `build` `.done`, `review` `.pending`, `team == .paused`; `resumeProject` → run completes, sprint `.done`.
  - `testApproveWhilePausedStaysPaused`: drawing with one approval gate; run until it waits; `pauseProject`; `approveGate` → gate `.done`, `isRunning(id) == false`, `team == .paused`.
  - `testRejectReturnsSprint`: run until gate waits; `rejectGate(note: "Use blue")` → sprint 1 `.returned` with reason containing "Use blue"; sprint 2 starts with the same tasks.
  - `testRelaunchPausesRunningProjects`: save a project JSON with `team: running` and a step `running`, build a new service over the same files → project `team == .paused`, step `.pending`, `isRunning == false`.
  - `testRelaunchMigratesOldProject`: project JSON without `team`, requirements step `done` → `team == .idle`, sprint 0 present.
- [ ] **Step 2: Run** `swift test --filter SprintServiceTests` — Expected: failures.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `swift test` — Expected: all pass.
- [ ] **Step 5: Commit** `git commit -am "Service: pause and resume, gates in sprints, safe relaunch"`

---

### Task 6: Backlog actions, routes and board data (Service + Server)

**Files:**
- Modify: `Sources/DamsonService/DamsonService+Sprints.swift`, `Sources/DamsonServer/Routes+Projects.swift`, `Sources/DamsonServer/DTO.swift`
- Test: `Tests/DamsonTests/SprintServiceTests.swift`

**Interfaces:**
- Produces (service, all write backlog files; `addTask` starts the next sprint when `team == .idle`):
  ```swift
  @discardableResult public func addTask(_ projectID: String, title: String, details: String) -> String?
  public func editTask(_ projectID: String, _ taskID: String, title: String?, details: String?) -> Bool
  public func moveTask(_ projectID: String, _ taskID: String, to index: Int) -> Bool
  public func deleteTask(_ projectID: String, _ taskID: String) -> Bool
  public func setSprintSize(_ projectID: String, _ n: Int)
  ```
- Routes (bodies decoded like existing ones; responses are the `ProjectView`):
  - `POST /api/projects/:id/tasks` `{title, description?}` → 201; empty title → 400 "A task needs a title."
  - `PATCH /api/projects/:id/tasks/:task` `{title?, description?}`; `POST /api/projects/:id/tasks/:task/move` `{index}`; `DELETE /api/projects/:id/tasks/:task` — false from the service → 409 "Only tasks in the backlog can be changed."
  - `PATCH /api/projects/:id` accepts `sprintSize`.
  - `POST /api/projects/:id/pause`, `POST /api/projects/:id/resume`.
  - None of these return 409 for a running project.
- `ProjectView` gains `board: [String: [String]]` (BoardColumn raw value → task ids, every column present), `sprint: Int?` (current sprint number), `activeSteps: [String]` (ids). `Project`'s own new fields are already encoded.

- [ ] **Step 1: Write the failing tests:**
  - `testAddTaskWhenIdleStartsSprint`: idle project after a run → `addTask` → run starts (`isRunning`), finishes with the new task `.done`.
  - `testEditingSprintTaskIs409`: live server test in the style of the existing route tests in `ServerTests.swift`: project with an open sprint (use `startSprint` on the model and `markRunningForTests`), `PATCH /tasks/T-001` → 409; `POST /tasks` while running → 201.
  - `testViewHasBoard`: `service.view(p)` encodes `board` with all five keys and `sprint`.
- [ ] **Step 2: Run** `swift test --filter SprintServiceTests` — Expected: failures.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `swift test` — Expected: all pass.
- [ ] **Step 5: Commit** `git commit -am "Server: backlog, sprint size, pause and resume routes; board on the project view"`

---

### Task 7: Notify when a team pauses on its own (menu-bar app)

**Files:**
- Modify: `Sources/DamsonUI/AppModel.swift`

**Interfaces:** Consumes `Project.team`, `Project.pauseReason`.

- [ ] **Step 1: Implement** in the existing `projectUpdated` handler: when `team == .paused`, `pauseReason` is non-empty and not "Paused by you.", and `notifiedPauses` (new `Set<String>` of `projectID + pauseReason`) does not contain it → `chime()` and `postSystemNotification(title: "\(p.name): paused", body: p.pauseReason)`. Clear the project's entries when `team != .paused`. Add paused projects to `menuBadge`'s count ("needs you").
- [ ] **Step 2: Run** `swift build` — Expected: builds.
- [ ] **Step 3: Commit** `git commit -am "Menu bar: notify when a project's team pauses"`

---

### Task 8: Backlog tab (web)

**Files:**
- Modify: `web/src/types.ts`, `web/src/pages/projects/ProjectPage.tsx`
- Create: `web/src/pages/projects/Backlog.tsx`, `web/src/pages/projects/sprints.css`

**Interfaces:**
- Produces in `types.ts`:
  ```ts
  export type TeamState = 'notStarted' | 'kickoff' | 'running' | 'paused' | 'idle'
  export type BoardColumn = 'backlog' | 'todo' | 'inProgress' | 'testing' | 'done'
  export interface BacklogTask { id: string; title: string; description: string; origin: 'kickoff' | 'user'; state: 'backlog' | 'sprint' | 'done' | 'dropped'; sprint?: number; returnedCount: number; returnReason: string; history: string[] }
  export interface Sprint { number: number; taskIDs: string[]; result?: 'done' | 'returned'; reason: string; startedAt: string; endedAt?: string }
  // Project gains: tasks, sprints, sprintSize, team, kickoffDone, pauseReason, board: Record<BoardColumn, string[]>, sprint?: number, activeSteps: string[]
  ```
- `TABS` becomes overview, board, backlog, process, progress, documents.
- Remove the Reopen button for rejected gates in `web/src/pages/projects/Progress.tsx` (rejecting now ends the sprint).
- Header buttons in `ProjectPage.tsx` by `team`: `notStarted` → Start (`POST /start`); `kickoff`/`running` → Pause (`/pause`) and Stop (`/stop`); `paused` → Resume (`/resume`) with `pauseReason` shown in the banner area; `idle` → text "Idle: add tasks to continue", no button. Keep "Retry" in Progress as is.
- `Backlog.tsx`: add form (title input, optional description textarea, Add button → `POST /tasks`); backlog list with drag to reorder (HTML5 drag and drop → `POST /tasks/:task/move {index}`), inline edit (`PATCH`), delete (`DELETE`, no confirm dialog: a task can be re-added); a returned badge with `returnReason` as title text; a sprint size number input (1–10, `PATCH /api/projects/:id {sprintSize}`); collapsed read-only sections "In this sprint" and "Done"; sprint history list (number, task ids, result, `endedAt`, and a link to `reports/sprints/sprint-NN/` opening the Documents tab).
- [ ] **Step 1: Implement.**
- [ ] **Step 2: Run** `cd web && npm run typecheck && npm test` — Expected: no errors, 7 tests pass.
- [ ] **Step 3: Commit** `git commit -am "Web: Backlog tab, team buttons"`

---

### Task 9: Board tab (web)

**Files:**
- Create: `web/src/pages/projects/Board.tsx`
- Modify: `web/src/pages/projects/sprints.css`, `web/src/pages/projects/ProjectPage.tsx`

**Interfaces:** Consumes `Project.board`, `sprint`, `team`, `activeSteps`, `stepInfo`, `tasks`.

- [ ] **Step 1: Implement** a five-column read-only board: header line "Sprint <n> · <Running|Waiting for your approval|Paused|Idle|Kickoff> · <titles of activeSteps>" (Waiting when any active step is a waiting approval), Pause/Resume button; cards show id, title, the agent (`steps[...].agentName` of the first running active step) in In progress and Testing, a "returned" badge; Done cards show "Sprint n". Clicking a card opens a popover with description and `history`. The Backlog column header has "+ Add task" opening the same form component as the Backlog tab (export it from `Backlog.tsx` as `AddTaskForm`). Columns scroll vertically; the board scrolls horizontally under 900 px.
- [ ] **Step 2: Run** `cd web && npm run typecheck && npm run build` — Expected: success.
- [ ] **Step 3: Commit** `git commit -am "Web: project board"`

---

### Task 10: End-to-end check

- [ ] **Step 1:** `swift test` — all pass; `cd web && npm test` — all pass.
- [ ] **Step 2:** `./scripts/make_app.sh`, relaunch Damson, open it in Chrome (Claude in Chrome, never the built-in pane). If the sign-in token cannot be read, use `web/dev` style preview with sample data instead and say so.
- [ ] **Step 3:** In a new project: Start → kickoff runs, backlog fills, sprint 1 starts; Board shows the cards moving; add a task during the sprint (lands in Backlog); Pause → stops after the step; Resume; check an existing project shows "sprint 0" and Idle.
- [ ] **Step 4:** Report results to the user; commit only if they ask.
