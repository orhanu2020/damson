import Foundation

// MARK: - Kickoff and sprint instructions, and the files Damson writes for agents

extension ProjectFlow {
    /// The kickoff agent writes the first backlog here.
    public static let backlogJSONFile = "handoff/backlog.json"
    /// Damson keeps the whole backlog here for agents (read-only for them).
    public static let backlogFile = "handoff/backlog.md"
    /// Damson writes the open sprint's tasks here.
    public static let sprintFile = "handoff/sprint.md"

    /// Where a sprint's reports are kept after it ends, e.g. "reports/sprints/sprint-03".
    public static func sprintArchive(_ number: Int) -> String { String(format: "reports/sprints/sprint-%02d", number) }

    /// A step that stands for a kickoff part (it is not part of the drawing; it picks the agent and the permissions).
    public static func kickoffStep(_ part: KickoffPart) -> FlowStep {
        FlowStep(kind: part == .analysis ? .requirements : .design, id: "kickoff-\(part.rawValue)")
    }

    /// The files a kickoff part must leave behind.
    public static func kickoffOutputs(_ part: KickoffPart) -> [String] {
        switch part {
        case .analysis: return ["handoff/01-analysis-and-requirements.md", backlogJSONFile]
        case .design: return ["handoff/02-design.md"]
        }
    }

    public static func kickoffInstruction(_ part: KickoffPart, project: Project) -> String {
        let h = header(project)
        switch part {
        case .analysis:
            return h + """
            KICKOFF, PART 1: business analysis and the backlog. The project is built in sprints; you prepare the whole product once.
            1. Read handoff/00-brief.md.
            2. Write handoff/01-analysis-and-requirements.md in Markdown for the whole product, with these sections: Business analysis (problem, goals, users and stakeholders, current process, scope); Overview and goals; Users and stakeholders; Functional requirements (numbered REQ-001, REQ-002 ... each one testable); Non-functional requirements; Acceptance criteria per requirement; Out of scope; Assumptions and open questions.
            3. Write \(backlogJSONFile): a JSON array of tasks, each {"title": "...", "description": "..."}. Order them most important first. Make each task small enough for one sprint (a few hours of work for a small team) and give each a description with what is done when it is finished, naming the REQ ids it covers. The first few tasks together must give a working minimal product. Write only the JSON array in that file.
            """
        case .design:
            return h + """
            KICKOFF, PART 2: high-level design. The project is built in sprints; this design guides every sprint.
            1. Read handoff/01-analysis-and-requirements.md and \(backlogJSONFile) (and handoff/00-brief.md for context).
            2. Write handoff/02-design.md in Markdown for the whole product: solution overview; architecture and main components; technology stack with reasons; data model; main screens or API endpoints with the main flows; how it is built, run and containerised; risks and open decisions.
            Keep it high-level: each sprint's Design step will add the details for its tasks.
            """
        }
    }

    /// Reads the kickoff's task list: the JSON array in the text (fences and prose around it are ignored).
    /// nil when there is no JSON array; entries without a title are skipped.
    public static func parseBacklog(_ text: String) -> [(title: String, details: String)]? {
        guard let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end,
              let data = String(text[start...end]).data(using: .utf8) else { return nil }
        struct Item: Decodable { var title: String?; var description: String? }
        guard let items = try? JSONDecoder().decode([Item].self, from: data) else { return nil }
        return items.compactMap { item in
            let title = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            return (title: title, details: (item.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// handoff/backlog.md: the whole backlog for agents.
    public static func backlogMarkdown(_ project: Project) -> String {
        func list(_ tasks: [BacklogTask]) -> String {
            tasks.isEmpty ? "(none)\n" : tasks.map { "- \($0.id) \($0.title)\n" }.joined()
        }
        let sprint = project.currentSprint.map { s in s.taskIDs.compactMap { project.task($0) } } ?? []
        let done = project.board[.done]?.compactMap { project.task($0) } ?? []
        return "# Backlog\n\nWritten by Damson. For context only: work on the tasks in \(sprintFile).\n\n"
            + "## In this sprint\n\n" + list(sprint) + "\n## Next\n\n" + list(project.backlog) + "\n## Done\n\n" + list(done)
    }

    /// handoff/sprint.md: the open sprint's tasks ("" when no sprint is open).
    public static func sprintMarkdown(_ project: Project) -> String {
        guard let s = project.currentSprint else { return "" }
        var text = "# Sprint \(s.number)\n\nThe tasks of this sprint. Work only on these.\n"
        for t in s.taskIDs.compactMap({ project.task($0) }) {
            text += "\n## \(t.id) \(t.title)\n\n"
            if !t.details.isEmpty { text += t.details + "\n" }
            if t.returnedCount > 0, !t.returnReason.isEmpty {
                text += "\nReturned before: \(t.returnReason). Read it and fix what it reports.\n"
            }
        }
        return text
    }

    /// Added after the project header of every step while a sprint is open.
    static func sprintBlock(_ project: Project) -> String {
        guard let s = project.currentSprint else { return "" }
        return """
        SPRINT \(s.number). The scope of this sprint is only the tasks in \(sprintFile) (the whole backlog is in \(backlogFile), for context only). The product built in earlier sprints is in app/ and must keep working. Update the shared documents; do not rewrite them from scratch.

        """
    }

    /// What a standard step does differently in a sprint.
    static func sprintNote(for kind: StepKind, project: Project) -> String? {
        guard project.currentSprint != nil else { return nil }
        switch kind {
        case .requirements:
            return "In this sprint: add or update the requirements for this sprint's tasks in handoff/01-analysis-and-requirements.md; tag each new REQ with its task id (for example \"REQ-014 (T-007)\"); do not delete earlier requirements."
        case .design: return "In this sprint: extend handoff/02-design.md for this sprint's tasks."
        case .build: return "In this sprint: implement this sprint's tasks on top of the existing app. In the build notice, list the task ids done."
        case .review, .test: return "In this sprint: check this sprint's tasks, and check that earlier features still work (regression)."
        case .approval, .provision, .deploy, .task: return nil
        }
    }
}
