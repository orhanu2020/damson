# Damson Web, Plan 2 of 3: Browser UI

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans (user chose Native). Steps use checkbox (`- [ ]`) syntax.

**Goal:** Every page of the SwiftUI app works in the browser at `http://127.0.0.1:<port>`: Office (rooms, people, chat, command box), Projects (list, new project with pictures and links, overview, process editor, progress, documents), Agents, Settings, approvals.

**Architecture:** React 18 + TypeScript + Vite app in `web/`, built to `web/dist` and copied into `Damson.app/Contents/Resources/web`. It loads `GET /api/state` once, then keeps a Zustand store current from `/api/events`. Every command is a REST call with `Authorization: Bearer <token>` (token from the sign-in link, kept in `localStorage`). The server gains enriched project views and a `/api/meta` endpoint so the browser never re-implements titles, roles, output files or gate warnings.

**Tech Stack:** React 18.3, TypeScript 5, Vite 5, Zustand 4, @xyflow/react 12 (process canvas), Vitest. No CSS framework: CSS variables with light and dark themes matching `Theme.swift`.

**Spec:** `docs/superpowers/specs/2026-11-26-damson-web-design.md`

## Global Constraints

- Same behaviour as the SwiftUI app: the same service calls, the same "not while running" rules (409s from the server are shown as messages).
- Text only: no voice controls anywhere.
- Token never in a cookie, never in a URL after sign-in (`history.replaceState`), never logged.
- Project files are opened through `/api/projects/:id/files/*` (served inert) or "Open on Mac" (`/api/mac/open`).
- Pictures are shrunk by the server; the browser sends base64.
- Works at 1024 px wide and up; dark and light follow the system.

## Review Focus

1. The server restarts or the socket drops → the UI reconnects, reloads `/api/state`, and shows a "Reconnecting…" line meanwhile.
2. A 401 (reset browser access, or opened without the link) → a clear "Open Damson from the menu bar" screen, no broken page.
3. Two tabs edit the same project → both show the latest project from `project.updated` (server is the source of truth; no local copies that drift).
4. An edit refused with 409 while running → the message shows; the UI state is not changed optimistically.
5. A chat reply streaming as many `chat.message` upserts → one bubble grows, no duplicates (upsert by id).

---

### Task 1: Server: project views and meta

**Files:** `Sources/DamsonServer/DTO.swift`, `Routes+State.swift`, `Routes+Projects.swift`; tests in `Tests/DamsonTests/ServerTests.swift`.

**Interfaces (produces):**
- `ProjectView: Encodable` = all `Project` fields flattened, plus `running: Bool`, `finished: Bool`, `examples: [String]` (picture paths), `links: [String]`, `missingRoles: [String]`, `stepInfo: [String: StepInfo]` where `StepInfo { title, outputFile?, role?, roleTitle?, icon (StepKind raw), canFail: Bool, crew: [String] (person ids), gateWarning? }`.
- `/api/state.projects` and every project response and `project.updated` event carry `ProjectView`.
- `GET /api/meta` → `{ stepKinds: [{kind,title,role?,canFail}], roles: [{id,title}], deployTargets: [{id,title,options:[{key,label,placeholder}]}], modes: [{id,title,summary,detail}], edgeConditions: [{id,label}], tools: [{name,description}], claudeModels: [String], agentRoles: [{id,title}] }`.

- [ ] Tests first: `testStateProjectsCarryStepInfo` (title "Requirements", outputFile `handoff/01-analysis-and-requirements.md`, role `businessAnalysis` for step `requirements`; `examples`/`links` reflect created project), `testMetaListsKindsModesTargets`, `testEventProjectUpdatedIsEnriched` (WS frame has `stepInfo`). Watch fail, implement, pass, commit.

### Task 2: Web scaffold, API client, store, live events

**Files:** `web/package.json`, `web/vite.config.ts`, `web/tsconfig.json`, `web/index.html`, `web/src/{main.tsx,App.tsx,api.ts,store.ts,types.ts,events.ts,theme.css}`, `web/src/store.test.ts`; `scripts/make_app.sh` (runs `npm ci && npm run build` in `web/` when `web/dist` is missing or older than `web/src`, copies `web/dist` → `Resources/web` in the bundle; falls back to `Resources/web` placeholder).

**Interfaces:** `api.get/post/put/patch/del(path, body?)` → JSON or throws `ApiError {status, message}`; `useStore` with `state` (from `/api/state`), `meta`, `connection: 'connecting'|'live'|'reconnecting'|'signedOut'`, `apply(event)`; `applyEvent(state, event)` pure reducer.

- [ ] Vitest first for `applyEvent`: `project.updated` replaces by id or prepends; `project.removed`; `project.log` appends and caps 300; `chat.message` upserts by id; `chat.cleared`; `person.status` null deletes; `approval.requested/resolved`; `settings.updated`; `company.updated`. Then implement; `npm test` passes; commit.

### Task 3: Shell, navigation, approvals

**Files:** `web/src/App.tsx`, `web/src/components/{Sidebar,ApprovalBanner,SignedOut,Toast}.tsx`.

- Sidebar: Office, Projects (with project list and status dots, "New project"), Agents, Settings, mirroring `Views.swift`. Approval banner on top for tool approvals (Approve once / Approve for this task / Deny) and for waiting gates (Open project). Routing with `history` (`/office`, `/projects/:id/:tab`, `/agents`, `/settings`).

### Task 4: Projects: list, new project, overview, progress, documents

**Files:** `web/src/pages/projects/{ProjectPage,NewProjectDialog,Overview,Progress,Documents,ModeMenu,EnvironmentDialog}.tsx`, `web/src/components/PictureInput.tsx` (choose, drop, paste; base64; unlimited).

- Header: name + rename, Start / Continue / Run again / Stop, mode menu (Bypass asks to confirm), Open folder on Mac, delete (confirm; refused while running).
- Overview: requirements editor + Save; Examples (thumbnails from files API, add/remove, links editor); Agents per step; Environments (edit dialog with target options from meta).
- Progress: steps in order with status, summary, error, Retry (`start {from}`), gates (Approve with note, Reject, Reopen, gate warning + "Approve anyway"), activity log.
- Documents: file list; view markdown/text inline; pictures inline; "Open on Mac".

### Task 5: Process editor

**Files:** `web/src/pages/projects/process/{ProcessEditor,StepNode,DocNode,NoteNode,StepPanel,EdgePanel,NotePanel}.tsx`.

- React Flow canvas: step nodes (icon, title, crew, status), document nodes under steps, notes, edges with condition labels (pass/fail colours), loop edges dashed.
- Drag moves (`moveStep`, `moveDocument`, `editNote` x/y on drag stop); connect handles → `connect`; delete edge → `setEdge remove`; palette to add steps (`addStep` at viewport centre) and notes; Tidy up (`arrangeSteps`); Reset process (confirm).
- Right panel for the selection: step (name, about, environment, extra instructions, agents add/remove, outputs add/rename/note/remove, inputs add/remove, duplicate, delete), edge (condition, label, delete), note (text, colour, delete).
- All edits go to `POST /process`; 409 shows the running message.

### Task 6: Office, chat, commands

**Files:** `web/src/pages/office/{Office,Room,PersonCard,ChatPanel,CommandBar}.tsx`.

- Rooms per team with person cards (status: working, reply bubble that fades), click to select (shift for several), team header selects the team. Selection kept per tab.
- Command bar: text + pictures (paste/drop/choose) → `/api/command` with selection; result selection applied. One person selected → chat panel (history, streaming bubbles, tool lines, pictures, Clear chat) and the bar sends `/api/people/:id/chat`.

### Task 7: Agents and Settings

**Files:** `web/src/pages/{Agents,Settings}.tsx`, `web/src/pages/agents/PersonDialog.tsx`.

- Agents: grouped by capability, used-in-projects list, add (team = first with room), edit (name, role, capability, team, Claude model from meta, skills picker with filter, tools on/off from meta), delete (confirm), clear chat, Add standard agents.
- Settings (no voice): Models by role (provider Claude/Ollama, model list from meta / Ollama models, thinking for Ollama), Use local models only / Claude defaults, Ollama address + refresh, Personality (style, answer detail), Notifications (sounds), Workspace (path + "Choose on Mac…"), Trust level, MCP reload + log.

### Task 8: Bundle, browser test, docs

- [ ] `./scripts/make_app.sh` builds the web app into the bundle; open via the menu; walk every page in the browser pane: create a project with pictures and links, rename, edit process, start, approve a gate, chat with an agent, edit an agent, change a setting; reset browser access shows the signed-out screen.
- [ ] README: "Damson in the browser" section. Commit.
