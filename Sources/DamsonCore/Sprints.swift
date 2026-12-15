import Foundation

// MARK: - Backlog and sprints

/// One piece of work in a project's backlog.
public struct BacklogTask: Codable, Identifiable, Equatable, Sendable {
    public enum Origin: String, Codable, Sendable { case kickoff, user }
    public enum State: String, Codable, Sendable { case backlog, sprint, done, dropped }

    /// "T-001", "T-002", … per project, never reused.
    public var id: String
    public var title: String
    /// What the user (or the kickoff) wrote about the task. Encoded as "description".
    public var details: String
    public var origin: Origin
    public var state: State
    /// The last sprint the task was in.
    public var sprint: Int?
    /// How many times a sprint gave the task back. Editing the task resets it.
    public var returnedCount: Int = 0
    /// Why it was last given back: a report path or the user's note ("" when never).
    public var returnReason: String = ""
    /// One line per sprint it was in, e.g. "Sprint 2: returned (reports/sprints/sprint-02/qa-test-report.md)".
    public var history: [String] = []

    public init(id: String, title: String, details: String, origin: Origin) {
        self.id = id; self.title = title; self.details = details; self.origin = origin; self.state = .backlog
    }

    enum CodingKeys: String, CodingKey {
        case id, title, details = "description", origin, state, sprint, returnedCount, returnReason, history
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        details = try c.decodeIfPresent(String.self, forKey: .details) ?? ""
        origin = try c.decodeIfPresent(Origin.self, forKey: .origin) ?? .user
        state = try c.decodeIfPresent(State.self, forKey: .state) ?? .backlog
        sprint = try c.decodeIfPresent(Int.self, forKey: .sprint)
        returnedCount = try c.decodeIfPresent(Int.self, forKey: .returnedCount) ?? 0
        returnReason = try c.decodeIfPresent(String.self, forKey: .returnReason) ?? ""
        history = try c.decodeIfPresent([String].self, forKey: .history) ?? []
    }
}

public enum SprintResult: String, Codable, Sendable { case done, returned }

public struct Sprint: Codable, Equatable, Sendable {
    public var number: Int
    public var taskIDs: [String]
    /// nil while the sprint runs.
    public var result: SprintResult?
    public var reason: String = ""
    public var startedAt: Date
    public var endedAt: Date?

    public init(number: Int, taskIDs: [String], result: SprintResult? = nil, reason: String = "", startedAt: Date = Date(), endedAt: Date? = nil) {
        self.number = number; self.taskIDs = taskIDs; self.result = result; self.reason = reason
        self.startedAt = startedAt; self.endedAt = endedAt
    }
}

/// What the project's team is doing. `ready`: waiting for the user to start the next sprint.
public enum TeamState: String, Codable, Sendable { case notStarted, kickoff, ready, running, paused, idle }

/// The two parts of the one-time kickoff.
public enum KickoffPart: String, Codable, Sendable, CaseIterable { case analysis, design }

/// The columns of the project board.
public enum BoardColumn: String, Codable, Sendable, CaseIterable { case backlog, todo, inProgress, testing, done }

extension Project {
    public static let plannedSprintsRange = 1...50

    /// Tasks waiting in the backlog, in order.
    public var backlog: [BacklogTask] { tasks.filter { $0.state == .backlog } }

    /// The sprint that is open (started, not ended).
    public var currentSprint: Sprint? { sprints.last.flatMap { $0.result == nil ? $0 : nil } }

    public func task(_ id: String) -> BacklogTask? { tasks.first { $0.id == id } }

    private mutating func newTaskID() -> String {
        defer { nextTaskNumber += 1 }
        return String(format: "T-%03d", nextTaskNumber)
    }

    /// Adds a task at the bottom of the backlog and returns its id.
    @discardableResult
    public mutating func addTask(title: String, details: String, origin: BacklogTask.Origin = .user) -> String {
        let task = BacklogTask(id: newTaskID(), title: title, details: details, origin: origin)
        tasks.append(task)
        return task.id
    }

    /// Adds the kickoff's tasks, in order, before the first task the user added.
    public mutating func addKickoffTasks(_ items: [(title: String, details: String)]) {
        let new = items.map { BacklogTask(id: newTaskID(), title: $0.title, details: $0.details, origin: .kickoff) }
        let at = tasks.firstIndex { $0.state == .backlog && $0.origin == .user } ?? tasks.count
        tasks.insert(contentsOf: new, at: at)
    }

    private func backlogIndex(_ id: String) -> Int? { tasks.firstIndex { $0.id == id && $0.state == .backlog } }

    /// Changes a task that is still in the backlog. Resets how often it was returned.
    public mutating func editTask(_ id: String, title: String?, details: String?) -> Bool {
        guard let i = backlogIndex(id) else { return false }
        if let title { tasks[i].title = title }
        if let details { tasks[i].details = details }
        tasks[i].returnedCount = 0
        return true
    }

    /// Moves a backlog task to a position in the backlog (clamped).
    public mutating func moveTask(_ id: String, toBacklogIndex index: Int) -> Bool {
        guard let i = backlogIndex(id) else { return false }
        let task = tasks.remove(at: i)
        let positions = tasks.indices.filter { tasks[$0].state == .backlog }
        let target = max(0, index)
        let at = target < positions.count ? positions[target] : (positions.last.map { $0 + 1 } ?? tasks.count)
        tasks.insert(task, at: at)
        return true
    }

    /// Deletes a backlog task. It stays in the list as dropped, so its id is never reused.
    public mutating func dropTask(_ id: String) -> Bool {
        guard let i = backlogIndex(id) else { return false }
        tasks[i].state = .dropped
        return true
    }

    public mutating func setPlannedSprints(_ n: Int) {
        plannedSprints = min(max(n, Self.plannedSprintsRange.lowerBound), Self.plannedSprintsRange.upperBound)
    }

    /// How many tasks the next sprint takes: the backlog shared over the planned sprints not used yet (rounded up).
    /// Every sprint from 1 on uses one, returned or not; past the plan a sprint takes the whole backlog.
    public var nextSprintSize: Int {
        let left = max(1, plannedSprints - sprints.filter { $0.number > 0 }.count)
        return (backlog.count + left - 1) / left
    }

    /// Picks the next tasks from the top of the backlog. nil when the backlog is empty or a sprint is open.
    @discardableResult
    public mutating func startSprint(now: Date = Date()) -> Sprint? {
        guard currentSprint == nil else { return nil }
        let picked = backlog.prefix(nextSprintSize).map(\.id)
        guard !picked.isEmpty else { return nil }
        let number = (sprints.map(\.number).max() ?? 0) + 1
        for i in tasks.indices where picked.contains(tasks[i].id) {
            tasks[i].state = .sprint; tasks[i].sprint = number
        }
        let sprint = Sprint(number: number, taskIDs: picked, startedAt: now)
        sprints.append(sprint)
        return sprint
    }

    /// Ends the open sprint. Done: its tasks are done. Returned: they go back to the top of the backlog, in order.
    public mutating func endSprint(_ result: SprintResult, reason: String, now: Date = Date()) {
        guard let s = sprints.indices.last, sprints[s].result == nil else { return }
        sprints[s].result = result; sprints[s].reason = reason; sprints[s].endedAt = now
        let sprint = sprints[s]
        switch result {
        case .done:
            for i in tasks.indices where sprint.taskIDs.contains(tasks[i].id) {
                tasks[i].state = .done
                tasks[i].history.append("Sprint \(sprint.number): done")
            }
        case .returned:
            var back: [BacklogTask] = []
            for id in sprint.taskIDs {
                guard let i = tasks.firstIndex(where: { $0.id == id }) else { continue }
                var t = tasks.remove(at: i)
                t.state = .backlog; t.returnedCount += 1; t.returnReason = reason
                t.history.append("Sprint \(sprint.number): returned" + (reason.isEmpty ? "" : " (\(reason))"))
                back.append(t)
            }
            let at = tasks.firstIndex { $0.state == .backlog } ?? tasks.count
            tasks.insert(contentsOf: back, at: at)
        }
    }

    /// Tasks of the last ended sprint that have now come back twice or more.
    public var stuckTasks: [BacklogTask] {
        guard let last = sprints.last, last.result == .returned else { return [] }
        return last.taskIDs.compactMap { task($0) }.filter { $0.state == .backlog && $0.returnedCount >= 2 }
    }
}

// MARK: - Board and sprint result

extension StepKind {
    /// The board column the sprint's cards are in while this step runs (nil: custom task, see `Project.column(of:)`).
    public var boardColumn: BoardColumn? {
        switch self {
        case .requirements, .design, .build, .review: return .inProgress
        case .approval, .provision, .deploy, .test: return .testing
        case .task: return nil
        }
    }
}

extension BoardColumn {
    var rank: Int { BoardColumn.allCases.firstIndex(of: self) ?? 0 }
}

extension Project {
    /// The column of a step. A custom task takes the column of the closest step it is connected from.
    public func column(of step: FlowStep) -> BoardColumn {
        var seen: Set<String> = [step.id]
        var queue = [step.id]
        while !queue.isEmpty {
            let id = queue.removeFirst()
            if let s = self.step(id), let c = s.kind.boardColumn { return c }
            for e in edges where !e.loop && e.to == id && seen.insert(e.from).inserted { queue.append(e.from) }
        }
        return .inProgress
    }

    /// Steps that are running or waiting for the user.
    public var activeSteps: [FlowStep] { steps.filter { $0.status == .running || $0.status == .waiting } }

    /// Where the open sprint's cards are: the furthest column of the active steps, else of the done steps, else To do.
    public var sprintColumn: BoardColumn {
        let from = activeSteps.isEmpty ? steps.filter { $0.status == .done } : activeSteps
        return from.map { column(of: $0) }.max { $0.rank < $1.rank } ?? .todo
    }

    /// Task ids per board column (every column present). Done: newest sprint first.
    public var board: [BoardColumn: [String]] {
        var b = Dictionary(uniqueKeysWithValues: BoardColumn.allCases.map { ($0, [String]()) })
        b[.backlog] = backlog.map(\.id)
        if let s = currentSprint { b[sprintColumn] = s.taskIDs }
        let done = tasks.enumerated().filter { $0.element.state == .done }
            .sorted { ($0.element.sprint ?? 0, -$0.offset) > ($1.element.sprint ?? 0, -$1.offset) }
        b[.done] = done.map(\.element.id)
        return b
    }

    private var badSteps: [FlowStep] {
        steps.filter { [.review, .test, .task].contains($0.kind) && $0.status == .done && $0.badVerdict }
    }

    /// Returned when a review, test or custom-task report said FAIL or a gate was rejected; done otherwise.
    public var sprintOutcome: SprintResult {
        !badSteps.isEmpty || steps.contains { $0.kind == .approval && $0.status == .rejected } ? .returned : .done
    }

    /// The report that made the sprint come back, if a report did.
    public var qualityReport: String? { badSteps.first?.outputFile }

    /// Older projects: one that already ran (or has its analysis) counts as kicked off, its run as sprint 0.
    public mutating func migrateToSprints(analysisFileExists: Bool) {
        guard team == .notStarted, sprints.isEmpty else { return }
        let ran = steps.contains { $0.kind == .requirements && $0.status == .done }
        guard ran || analysisFileExists else { return }
        team = .idle
        kickoffDone = KickoffPart.allCases
        sprints = [Sprint(number: 0, taskIDs: [], result: .done, reason: "Earlier run", startedAt: createdAt, endedAt: createdAt)]
    }
}
