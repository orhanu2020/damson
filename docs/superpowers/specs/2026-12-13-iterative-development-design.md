# Iterative development: backlog, sprints and a board

Date: 2026-12-13. Status: design, waiting for approval.

## 1. Intent

Today a Damson project is built once: it runs its process (the drawing on the Process tab) a single time,
and when every step is done the project is "finished". Real software is built in iterations: a high-level
design, a backlog of tasks, then sprints that each take some tasks and analyse, develop and test them. New
work, including the customer's remarks after seeing a result ("this should be like this"), goes into the
backlog and a later sprint picks it up.

Damson should work the same way, so a project keeps growing after its first version instead of being
frozen.

## 2. Goals, non-goals, anti-goals

Goals
- Every project has a **backlog**: an ordered list of tasks the user can add to, edit, reorder and delete at any time.
- After a one-time **kickoff** (requirements, high-level design, first backlog), the team runs **sprints on its own**,
  one after another, until the backlog is empty; then it waits for new tasks.
- **The drawing is the recipe of one sprint.** Each sprint runs the project's process once, scoped to that sprint's tasks.
- The user can **pause** the team at any time and **resume** later, and add tasks while it runs.
- Each project has a read-only **board** (kanban) that shows where every task is.

Non-goals (this version)
- Pictures or links on individual tasks (the project-level examples keep working for every sprint).
- An agent that splits a free-text remark into several tasks: a remark becomes one task as written.
- Time-boxed sprints, estimates, story points, velocity charts.
- Dragging cards between board columns.
- Running two sprints of one project at the same time.

Anti-goals (a failure even if it works)
- The team loops forever on a task it cannot finish.
- A sprint's scope changes under the team's feet while it runs.
- Cards on the board that claim progress the process has not made.
- Existing projects broken or their documents lost.

## 3. Decisions made with the user

| Question | Decision |
|---|---|
| Between sprints | Sprints run on their own; the user can pause, and add tasks while a sprint runs. |
| What the drawing means | The drawing is applied to each sprint (one run of the process per sprint, for that sprint's tasks). |
| Backlog | Kept as a task list the user can add to. |
| Board | A simple kanban board per project, only to see progress. |
| How cards move | Cards follow the sprint: all tasks of a sprint move together as the sprint passes the steps. |

## 4. Approaches considered

**What the drawing means.**
(A, chosen) The drawing is one sprint: each sprint runs the whole process once for its tasks. The user keeps
control of how a sprint works and the process editor stays meaningful.
(B) The drawing is one task: every task goes through the whole process alone. Finer, but 30 tasks means 30 full
runs, approvals included. Rejected.

**Between sprints.**
(A, chosen) Sprints run back to back; the user can pause and add tasks at any time.
(B) The user reviews every sprint and approves the next one. More control, but nothing moves while the user is away. Rejected by the user.

**How the board knows where a card is.**
(A, chosen) Cards follow the sprint: the column comes from which step of the drawing the sprint is in.
Always truthful, no extra demands on agents; the tasks of one sprint always share a column.
(B) Agents report per task in a fixed format. Finer, but cards stick or jump whenever an agent reports wrongly. Rejected.

## 5. The design

### 5.1 Tasks and the backlog

A task has: id (`T-001`, `T-002`, … per project, never reused), title, description (Markdown, may be empty),
origin (`kickoff` or `user`), state, the sprint it is or was in, how many times it was returned, and the
reason it was last returned (a report path or the user's note).

Task states: `backlog`, `sprint` (picked for the running sprint), `done`, `dropped` (deleted by the user; kept so ids are not reused).

The backlog is the tasks in state `backlog`, in the user's order. The user can, at any time:
- add a task (title required, description optional); it goes to the **bottom** of the backlog;
- edit a task's title and description, reorder the backlog (drag), and delete a task, as long as the task is in the backlog;
- not change tasks that are in the running sprint or done.

Damson keeps `handoff/backlog.md` in the project folder up to date (generated, read-only for agents) so agents can
see the whole backlog, and writes `handoff/sprint.md` at the start of each sprint (5.4).

### 5.2 Kickoff (once per project)

When the user starts a project that has never run, the kickoff runs before sprint 1. It is a fixed stage, not part
of the drawing, and uses the project's mode (permissions) like any step.

1. **Analysis and backlog** (an agent with the Business Analysis capability): reads the brief and the examples, writes
   `handoff/01-analysis-and-requirements.md` for the whole product, and `handoff/backlog.json`: an ordered list of
   tasks `{ "title", "description" }`, each small enough for one sprint, most important first, with a working
   minimal product in the first few tasks.
2. **High-level design** (Design capability): writes `handoff/02-design.md` for the whole product: architecture,
   stack, data model, main screens.

Damson reads `backlog.json` and adds the tasks (origin `kickoff`) **before** any tasks the user already added. If the
file is missing or not valid JSON, the kickoff fails like a broken step (5.5, kind 2); Resume retries only the
kickoff part that failed. The Progress tab shows the kickoff as its
own phase with the same log.

### 5.3 Sprints

A sprint picks up to **sprint size** tasks from the top of the backlog. Sprint size is a per-project setting,
default 3, from 1 to 10. Sprints are numbered from 1.

At the start of a sprint Damson:
1. marks the picked tasks `sprint`;
2. writes `handoff/sprint.md` (sprint number, each task's id, title and description, and for returned tasks the
   reason and report they came back with);
3. resets every step of the drawing to pending (rework rounds and loop counters to zero), exactly like "run all" today;
4. runs the drawing.

Every step's instruction gets a **sprint block** after the project header: it is sprint N; the scope is only the
tasks in `handoff/sprint.md`; the product built in earlier sprints is in `app/` and must keep working; update the
shared documents instead of rewriting them. The standard step instructions change accordingly:
- Requirements: add or update the requirements for this sprint's tasks in `handoff/01-analysis-and-requirements.md`,
  tagging each new REQ with its task id; do not delete earlier requirements.
- Design: extend `handoff/02-design.md` for this sprint's tasks.
- Development: implement this sprint's tasks on top of the existing app; the build notice lists the task ids done.
- Code review and Test: check this sprint's tasks and that earlier features still work (regression).
- Custom tasks, provision and deploy: only the sprint block is added.

When the drawing finishes, Damson decides the sprint's result (a function in DamsonCore):
- **returned** if any review, test or custom-task report written in this sprint ends with a FAIL verdict, including
  when the drawing took an "on fail" branch the user drew to its end, or a review or test failed with no rework loop
  to go back to (today that stops the run; in a sprint it returns the tasks instead);
- **done** otherwise.

When the sprint is **done**: its tasks become `done`, the sprint's reports
(`reports/` and `deploy/` files written in this sprint) are copied to `reports/sprints/sprint-NN/`, and the next
sprint starts if the backlog has tasks and the team is not paused. With an empty backlog the team goes idle; adding a
task starts the next sprint by itself (unless paused).

Approval gates in the drawing keep working: a sprint waits at each gate for the user. Nothing in the drawing is
changed automatically; the user removes gates if sprints should run without stopping.

### 5.4 Pause and resume

The team state (Kickoff, Running, Paused, Idle) is saved with the project. *(Builder-check call)*: if Damson quits
or crashes while a sprint runs, the project comes back **Paused** after relaunch, the interrupted step goes back to
pending, and the user is notified; Resume re-runs that step. Agents never start by themselves after a restart.

- **Pause**: the team finishes the step it is on, then stops. The board and Progress tab say "Paused". A gate that is
  waiting stays waiting.
- **Resume**: carries on from where it stopped (the same sprint, the next pending step), or starts the next sprint.
- The existing **Stop** (cancel now) stays; after it, Resume re-runs the interrupted step.
- Tasks added while paused or during a sprint go to the backlog, never into the running sprint.
- *(Builder-check call)* Approving a waiting gate while paused records the approval; the sprint carries on only after
  Resume. Rejecting a gate ends the sprint (5.5), so "Reopen gate" is not offered in sprint projects.

### 5.5 When a sprint fails

Two kinds of failure:

1. **The work was not good enough**: a review or test still fails after the rework rounds (today:
   "still reports problems after 3 rework rounds"), or the user **rejects** an approval gate. The sprint ends as
   **returned**: its tasks go back to the **top** of the backlog, in their order, with the reason (the failing report,
   copied into the sprint archive, or the user's rejection note), and their returned count goes up. The next sprint
   starts by itself and sees the reason in `handoff/sprint.md`.
   If any task of the sprint has now been returned **twice**, the team **pauses** instead and Damson notifies the user
   (chime and macOS notification, like gates), so it never loops forever. *(Builder-check call)* The count is per
   task, for its whole life. When the team paused because of it, the user can edit the task (which resets its
   count), delete it, or just Resume, which lets it try once more; if it comes back again the team pauses again.
2. **Something broke**: no agent for a step, a missing output file, a missing input, an agent or tool error, a failed
   provision or deploy (`Status: FAILED`). The team **pauses** on the failed step, as the process stops today, and
   notifies the user. Resume retries that step.

### 5.6 The board

A new **Board** tab on the project page, read-only, five columns:

| Column | Holds |
|---|---|
| Backlog | tasks in the backlog, in order; returned tasks show a "returned" badge with the reason on hover |
| To do | the running sprint's tasks before its first step starts (and while paused before it) |
| In progress | the running sprint's tasks while the sprint is in Requirements, Design, Development or Code review (custom tasks: see below) |
| Testing | the running sprint's tasks while the sprint is in an approval, provision, deploy or test step |
| Done | done tasks, newest first, each with its sprint number |

Above the columns: the sprint number and state (Running, Waiting for your approval, Paused, Idle, Kickoff),
the step the sprint is on, and Pause/Resume. Each card shows the task id, title and, in In progress and Testing,
the name of the agent working on the current step. Clicking a card shows its description and history (sprints it
was in, returns and reasons). The board updates live through the existing events.

A custom task step takes the column of the closest earlier step it is connected from (In progress if none).
*(Builder-check call)* When parallel branches put the sprint in several steps at once, the cards show the furthest
column of those steps (Testing beats In progress), and the header lists every active step and any gate waiting.

### 5.7 Backlog tab

A second new tab, **Backlog**, for managing tasks: an add box (title, optional description) at the top, the
backlog list below it (drag to reorder, edit, delete), then the running sprint's tasks and done tasks, read-only,
collapsed. Adding a task is also possible from the board's Backlog column header ("+ Add task", which opens the
same form).

Sprint size and the sprint history (each sprint: number, tasks, result done/returned, link to its archived reports)
are on this tab too.

### 5.8 Existing projects

Existing projects keep their files and step history. On load:
- a project whose Requirements step is done (or whose `handoff/01-analysis-and-requirements.md` exists) is treated
  as kicked off, with an empty backlog, and Idle. *(Builder-check call)* Its earlier run, finished or not, is
  recorded as a closed "sprint 0" in the history with no tasks; step statuses are left as they are until sprint 1
  starts and resets them. Nothing of the old run is resumed; files are kept;
- any other project starts with the kickoff when run.

The Start button becomes **Start** (never run: kickoff then sprints) / **Resume** (paused or idle with tasks).
"Run from this step" in the process editor stays, and re-runs the current sprint from that step.

### 5.9 Where things live

- The model (tasks, sprints, sprint size, team state) is stored in the project's JSON with the rest of the project,
  with defaults so older files load.
- Sprint logic (picking tasks, ending a sprint, returning tasks, the board column of a sprint) lives in DamsonCore
  and is unit-tested there; the running loop in DamsonService.
- The server exposes the backlog actions (add, edit, reorder, delete, sprint size) and pause/resume as REST calls
  with the same token, Host and Origin checks as today; changes reach the browser through the existing project
  events. Backlog edits are allowed while a sprint runs (unlike process edits, which stay blocked).
- The web UI adds the Board and Backlog tabs.

## 6. Constraints

- Mac only, local server on 127.0.0.1, same security model as the web design (bearer token, Host/Origin checks).
- Agents work only from files; everything a sprint needs is in `handoff/`.
- Works in every project mode, plan mode included (in plan mode sprints produce plans, and tasks still move on).

## 7. Left to the builder

- Exact wording of the sprint block and the kickoff instructions.
- The JSON shape for tasks and sprints, and the REST paths.
- Card and column styling, matching the existing theme; how the card detail opens (popover or side panel).
- Whether `handoff/backlog.md` is rewritten on every change or at sprint start (it must be current when a step starts).
