# Damson Web, Plan 1 of 3: Headless Service and Local Server

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move Damson's app logic out of SwiftUI into a headless `DamsonService`, and serve it over a secured HTTP + WebSocket API on 127.0.0.1, while the existing SwiftUI app keeps working unchanged.

**Architecture:** New module `DamsonService` takes everything non-visual from `AppModel`, `AppModel+Projects` and `AppModel+Company`, and publishes `ServiceEvent`s to subscribers. `AppModel` becomes a thin SwiftUI wrapper over it (selection, sheets, voice, notifications). New module `DamsonServer` (Hummingbird 2) exposes the service as REST + one WebSocket, guarded by a session token, Host and Origin checks. `DamsonApp` starts the server next to the SwiftUI windows (internal preview until Plan 3).

**Tech Stack:** Swift 5.9 package, macOS 14, Combine (no SwiftUI in the new modules), Hummingbird 2 + HummingbirdWebSocket + HummingbirdTesting, XCTest, Security framework (Keychain).

**Spec:** `docs/superpowers/specs/2026-11-26-damson-web-design.md`

**The other plans:** Plan 2 builds the React web UI in `web/` against this API. Plan 3 reaches parity, removes the SwiftUI windows and `DamsonVoice`, and makes the app menu-bar only. They are written after this plan lands, from the API it actually produces.

## Global Constraints

- macOS 14+, Mac only. `DamsonService` and `DamsonServer` must not `import SwiftUI` or `import AppKit` (exception: `DamsonServer/MacActions.swift` may import AppKit for `NSWorkspace`/`NSOpenPanel`).
- Behaviour is moved, not rewritten: prompts, policies, gate logic, command parsing and approval-by-words stay identical. Existing tests stay green at every commit.
- Bind to `127.0.0.1` only. Port chosen on first launch (free port), remembered in `DamsonSettings.webPort`.
- Session token: 256-bit random, base64url, kept in Keychain (service `app.damson.web`, account `session`) across launches; cookie `damson_session`, `HttpOnly`, `SameSite=Strict`, `Path=/`, `Max-Age=31536000`.
- Reject a request whose `Host` is not `127.0.0.1:<port>` or `localhost:<port>` (403), and whose `Origin`, when present, is not `http://127.0.0.1:<port>` or `http://localhost:<port>` (403). No CORS headers.
- Commands go over REST only; the WebSocket `/api/events` is server → browser only.
- File endpoints serve only paths whose resolved real path is inside the project folder (or, for Mac actions, the workspace).
- Data files and formats are unchanged (`Company.load/save`, `ProjectStore`, `DamsonSettings`, SQLite).
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. A page on another site, or a DNS-rebinding host such as `Host: evil.test:<port>`, calls the API → 403, nothing runs. (Task 6 tests.)
2. A file request with `../`, an absolute path, or a symlink inside the project pointing outside it → 404, no bytes leaked. (Task 8 tests.)
3. Two browser tabs open, one closes mid-stream → the other keeps receiving events and the service never blocks on a slow socket (`bufferingNewest(500)`). (Task 2 and Task 7 tests.)
4. A process edit or start request while the project is running → 409 with a message, as the SwiftUI app disables those controls. (Task 8 tests.)
5. The saved port is taken by another program at launch → pick a new free port, save it, log it; never fail to start. (Task 10 test.)

---

## File Structure

```
Sources/DamsonService/
  DamsonService.swift          core object: state, init, start(), subscribe(), shutdown
  ServiceEvent.swift           ServiceEvent enum (Codable), EventHub (multi-subscriber)
  ChatMessage.swift            ChatMessage + PersonStatus, moved from DamsonUI, now Codable
  DamsonService+Projects.swift moved from AppModel+Projects (all of it, incl. runStep)
  DamsonService+Company.swift  moved from AppModel+Company (minus selection), runCommand
  DamsonService+Settings.swift settings, MCP, Ollama, approvals, disk sync
Sources/DamsonServer/
  AccessGuard.swift            token / Host / Origin checks (pure)
  SessionToken.swift           Keychain load-or-create, reset
  PathGuard.swift              safe resolution of project-relative paths
  DamsonServer.swift           Hummingbird app: routes, middleware, start/stop, port choice
  Routes+State.swift           /api/state, /api/events, auth exchange, static files
  Routes+Projects.swift        project endpoints
  Routes+Company.swift         people, teams, chat, command, approvals, settings
  MacActions.swift             reveal in Finder, open file, choose workspace (AppKit)
  DTO.swift                    request/response bodies
Sources/DamsonUI/AppModel*.swift  shrink to wrappers
Sources/DamsonApp/main.swift      start server
Resources/web-placeholder/index.html  shown until Plan 2 ships the real UI
Tests/DamsonTests/ServiceTests.swift, ServerTests.swift
```

---

### Task 1: Commit the pending examples work

**Files:** the uncommitted changes in `Sources/DamsonCore/Engine.swift`, `Sources/DamsonCore/Projects.swift`, `Sources/DamsonUI/AppModel+Projects.swift`, `Sources/DamsonUI/ProjectsView.swift`, plus `docs/superpowers/`.

- [ ] **Step 1:** `swift build && swift test`. Expected: build OK, 95 tests, 0 failures.
- [ ] **Step 2:** Commit.
```bash
git add Sources docs/superpowers
git commit -m "Add example pictures and links to projects; web design and plan"
```

### Task 2: DamsonService module, ChatMessage and events

**Files:**
- Modify: `Package.swift` (target `DamsonService`, deps `DamsonSupport, DamsonProviders, DamsonStore, DamsonTools, DamsonCore`; add it to `DamsonUI` and `DamsonTests` deps)
- Create: `Sources/DamsonService/ServiceEvent.swift`, `Sources/DamsonService/ChatMessage.swift`
- Modify: `Sources/DamsonUI/AppModel.swift` (remove `ChatMessage`), `Sources/DamsonUI/AppModel+Company.swift` (remove `PersonStatus`), add `import DamsonService` where used
- Test: `Tests/DamsonTests/ServiceTests.swift`

**Interfaces:**
- Produces:
  - `public struct ChatMessage: Identifiable, Equatable, Codable, Sendable` with `id: String` (UUID string, was `UUID`), `kind: Kind` (`Codable` enum `user, assistant, system, tool`), `text`, `date`, `viaVoice`, `images: [Data]` (encodes as base64 strings), `isLive`.
  - `public enum PersonStatus: Equatable, Codable, Sendable { case working; case replied(String) }`
  - `public enum ServiceEvent: Encodable, Sendable` with cases `projectUpdated(Project)`, `projectRemoved(id: String)`, `projectLog(projectID: String, line: String)`, `personStatus(personID: String, status: PersonStatus?)`, `chatMessage(personID: String, message: ChatMessage)` (upsert by `message.id`), `chatCleared(personID: String)`, `companyUpdated(Company)`, `approvalRequested(ApprovalRequest)`, `approvalResolved(id: String)`, `settingsUpdated(DamsonSettings)`, `notice(String)`. Encodes as `{"type": "<dotted.name>", "payload": {...}}` with types `project.updated`, `project.removed`, `project.log`, `person.status`, `chat.message`, `chat.cleared`, `company.updated`, `approval.requested`, `approval.resolved`, `settings.updated`, `notice`.
  - `public final class EventHub: @unchecked Sendable { func subscribe() -> AsyncStream<ServiceEvent>; func publish(_: ServiceEvent) }`, each stream `bufferingPolicy: .bufferingNewest(500)`, removed on termination (pattern of `DamsonCore/EventBus.swift`).
  - `Project`, `Company`, `DamsonSettings` must be `Encodable` (they are `Codable` already; add conformance where missing).

- [ ] **Step 1: Write failing tests** in `ServiceTests.swift`:
```swift
func testEventEncodesTypeAndPayload() throws {
    let data = try JSONEncoder().encode(ServiceEvent.projectLog(projectID: "p1", line: "hi"))
    let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    XCTAssertEqual(obj["type"] as? String, "project.log")
    XCTAssertEqual((obj["payload"] as? [String: Any])?["line"] as? String, "hi")
}
func testHubDeliversToEverySubscriberAndSurvivesOneEnding() async {
    let hub = EventHub()
    var a: AsyncStream<ServiceEvent>? = hub.subscribe()
    let b = hub.subscribe()
    a = nil                                    // first tab closes
    hub.publish(.notice("x"))
    var it = b.makeAsyncIterator()
    guard case .notice("x")? = await it.next() else { return XCTFail() }
    _ = a
}
func testChatMessageImagesRoundTripAsBase64() throws {
    var m = ChatMessage(kind: .user, text: "t"); m.images = [Data([1, 2, 3])]
    let back = try JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(m))
    XCTAssertEqual(back.images, [Data([1, 2, 3])]); XCTAssertEqual(back.id, m.id)
}
```
- [ ] **Step 2:** `swift test --filter ServiceTests`. Expected: compile failure (`ServiceEvent` undefined).
- [ ] **Step 3:** Implement the types above; move `ChatMessage`/`PersonStatus` out of `DamsonUI`; fix call sites (`id` is now `String`).
- [ ] **Step 4:** `swift test`. Expected: all pass (95 + 3).
- [ ] **Step 5:** Commit `"Add DamsonService module with events and Codable chat messages"`.

### Task 3: Move project logic into DamsonService

**Files:**
- Create: `Sources/DamsonService/DamsonService.swift`, `Sources/DamsonService/DamsonService+Projects.swift`
- Modify: `Sources/DamsonUI/AppModel.swift`, delete `Sources/DamsonUI/AppModel+Projects.swift` content (keep file only if wrappers are needed), `Sources/DamsonUI/ProjectsView.swift`, `ProcessEditorView.swift` call sites
- Test: `Tests/DamsonTests/ServiceTests.swift`

**Interfaces:**
- Produces: `@MainActor public final class DamsonService: ObservableObject` with
  - `public init(engine: DamsonEngine, settings: DamsonSettings, projectsFile: URL? = nil, companyFile: URL? = nil)`: `nil` files mean today's defaults; tests pass temp files.
  - `@Published public private(set) var projects: [Project]`, `projectLog: [String: [String]]`, `personStatus: [String: PersonStatus]`, `company: Company` (settable via methods only).
  - `public let events: EventHub`; `public func subscribe() -> AsyncStream<ServiceEvent>` (= `events.subscribe()`).
  - Every public method of today's `AppModel+Projects` with the same name and parameters, `public`, e.g. `createProject(name:brief:pictures:links:) -> Project`, `renameProject(_:to:)`, `startProject(_:from:all:)`, `approveGate(_:_:note:anyway:)`, `addExamplePictures`, `removeExample`, `setExampleLinks`, the process-edit methods, `isRunning(_:) -> Bool`.
  - Every mutation of a project publishes `.projectUpdated(project)` (once per call, after the change); `log` publishes `.projectLog`; delete publishes `.projectRemoved`.
- `AppModel` holds `public let service: DamsonService`, forwards `service.objectWillChange` into its own `objectWillChange`, and exposes `var projects: [Project] { service.projects }` etc. so SwiftUI views change only where they call methods (`model.service.renameProject…` or thin forwarding methods; choose forwarding methods to keep view diffs small).
- UI-only state stays in `AppModel`: `selectedProjectID`, `showNewProject`, `openProject`, `pendingStepAgent`, `companySheet`.

- [ ] **Step 1: Failing tests** (temp folders as workspace; `DamsonStore.inMemory()`):
```swift
func testCreateProjectWritesBriefExamplesAndLinksAndPublishes() async throws
// create with 2 pictures + ["https://a.test"]; assert files handoff/00-brief.md,
// handoff/examples/example-01.png, example-02.png, links.md == "https://a.test";
// first event from subscribe() is .projectUpdated with the new id.
func testRenameKeepsFolder() // name changes, folder path unchanged, whitespace-only name ignored
func testRemoveExampleRefusesPathsOutsideExamples() // removeExample(file: "handoff/00-brief.md") leaves it in place
```
- [ ] **Step 2:** Run: expected FAIL (no `DamsonService.init`).
- [ ] **Step 3:** Move the code. Replace `withAnimation` with plain assignments. Keep `runStep` exactly as is.
- [ ] **Step 4:** `swift test` all green; `./scripts/make_app.sh && open build/Damson.app`: create a project, rename it, start it, see progress. Expected: identical to before.
- [ ] **Step 5:** Commit `"Move project logic into DamsonService"`.

### Task 4: Move company, chat and command logic

**Files:**
- Create: `Sources/DamsonService/DamsonService+Company.swift`
- Modify: `Sources/DamsonUI/AppModel+Company.swift` (keeps selection + voice glue only), `CompanyView.swift`, `AgentsView.swift`, `CompanyManager.swift` call sites
- Test: `ServiceTests.swift`

**Interfaces:**
- Produces on `DamsonService`:
  - `@Published public private(set) var personChats: [String: [ChatMessage]]`, `personResponding: Set<String>`.
  - `public func chat(with personID: String, text: String, images: [Data]) async`: publishes `.chatMessage` for the user message, then an upsert per sentence on the same assistant message, `.chatMessage` for each tool line, `.personStatus` working → nil.
  - `public func clearChat(_ personID: String)` → `.chatCleared`.
  - `public struct CommandResult: Codable, Sendable { public var handled: Bool; public var selection: [String] }`
  - `public func runCommand(_ text: String, images: [Data], selection: [String]) async -> CommandResult`: today's `runCompanyCommand` logic, with `selectedPeople` replaced by the `selection` argument and the new selection returned instead of assigned. "Open chat" = `selection.count == 1`.
  - `public var onReplySentence: ((String) -> Void)?`: set by `AppModel` to speak replies while voice still exists (removed in Plan 3). Replaces the `speak` parameters.
  - Team/person editing methods (`addTeam`, `addPerson`, `updatePerson`, `deletePerson`, `setupDeliveryTeams`, `reloadSkills`) moved as they are; each publishes `.companyUpdated`.

- [ ] **Step 1: Failing tests** (use the Turkish test company from `CompanyTests`; a stub `TeamAgent` injected through `init(..., teamAgent: TeamAgent = LangGraphTeamAgent())`):
```swift
func testSelectCommandReturnsSelectionWithoutSending() async
// runCommand("Select Ayşe", images: [], selection: []) == CommandResult(handled: true, selection: ["ayse"]); personChats["ayse"] == nil
func testUnaddressedCommandWithNoSelectionIsNotHandled() async
// runCommand("hello", [], []) .handled == false
func testApprovalByWordsWinsOverChat() async
// with a pending approval in the engine, runCommand("approve", [], ["ayse"]).handled == true and no chat message added
```
- [ ] **Step 2:** Run: expected FAIL.
- [ ] **Step 3:** Move the code; `AppModel.runCompanyCommand` calls `service.runCommand(text, images:, selection: Array(selectedPeople))` and assigns the returned selection.
- [ ] **Step 4:** `swift test` green; in the app, chat with one agent and command two people by name. Expected: same as before.
- [ ] **Step 5:** Commit `"Move company, chat and commands into DamsonService"`.

### Task 5: Move settings, approvals, MCP, Ollama and disk sync

**Files:**
- Create: `Sources/DamsonService/DamsonService+Settings.swift`
- Modify: `Sources/DamsonUI/AppModel.swift` (keeps voice, hot keys, sounds, system notifications), `SettingsView.swift`

**Interfaces:**
- Produces on `DamsonService`: `@Published public private(set) var settings`, `approvals: [ApprovalRequest]`, `notice`, `mcpLog`, `ollamaModels`, `localPresetMessage`; `public func updateSettings(_ s: DamsonSettings)` (saves, `engine.updateSettings`, publishes `.settingsUpdated`); `public func resolveApproval(id: String, _ decision: ApprovalDecision)`; `useLocalModelsOnly()`, `refreshOllamaModels()`, `reloadMCP()`; `public func start() async` (bus subscription → approvals + `.approvalRequested/.approvalResolved`, 1.5 s disk sync timer, MCP load, Ollama refresh); `public func shutdown()`.
- Add to `DamsonSettings` (Codable, default when missing): `public var webPort: Int? = nil`.
- `AppModel` subscribes to `service.subscribe()` for `.approvalRequested` to play the sound, speak and post the macOS notification (today's `alert`/`postSystemNotification`).

- [ ] **Step 1: Failing test:** `testSettingsWithoutWebPortDecode()`: decode today's settings JSON (fixture string without `webPort`) → `webPort == nil`; encode/decode round-trip keeps `webPort = 5173`.
- [ ] **Step 2:** Run: FAIL.
- [ ] **Step 3:** Move the code.
- [ ] **Step 4:** `swift test` green; in the app, trigger a tool approval in an agent chat. Expected: banner, sound and notification as before; approving works.
- [ ] **Step 5:** Commit `"Move settings, approvals and background sync into DamsonService"`.

### Task 6: AccessGuard, SessionToken, PathGuard

**Files:**
- Modify: `Package.swift`: dependencies `.package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0")`, `.package(url: "https://github.com/hummingbird-project/hummingbird-websocket.git", from: "2.0.0")`; target `DamsonServer` (deps `DamsonService`, `Hummingbird`, `HummingbirdWebSocket`); tests add `HummingbirdTesting`. Pin the exact versions resolved in `Package.resolved`.
- Create: `Sources/DamsonServer/AccessGuard.swift`, `SessionToken.swift`, `PathGuard.swift`
- Test: `Tests/DamsonTests/ServerTests.swift`

**Interfaces:**
- `public struct AccessGuard: Sendable { init(port: Int, token: String); func check(host: String?, origin: String?, cookieToken: String?) -> AccessDecision }` where `enum AccessDecision: Equatable { case allow, forbidden(String), unauthorized }`. Host/Origin failures → `forbidden`; missing/wrong cookie → `unauthorized`. Token compare in constant time.
- `public enum SessionToken { static func loadOrCreate() -> String; static func reset() -> String }` (Keychain generic password, service `app.damson.web`, account `session`; 32 random bytes via `SecRandomCopyBytes`, base64url without padding).
- `public enum PathGuard { static func resolve(_ relative: String, inside root: URL) -> URL? }`: rejects absolute paths, empty, any `..` component after standardising, and any result whose `resolvingSymlinksInPath()` is not under `root.resolvingSymlinksInPath()`.

- [ ] **Step 1: Failing tests:**
```swift
func testGuardAllowsLocalHostsWithToken()      // "127.0.0.1:4100" and "localhost:4100", origin nil or same, token ok → .allow
func testGuardRejectsRebindingHost()           // host "evil.test:4100" → .forbidden
func testGuardRejectsForeignOrigin()           // origin "https://evil.test" → .forbidden
func testGuardRejectsWrongPortOrigin()         // origin "http://127.0.0.1:9999" → .forbidden
func testGuardRequiresToken()                  // cookieToken nil or "x" → .unauthorized
func testPathGuardRejectsTraversalAbsoluteAndSymlinkEscape()
// "../x", "/etc/passwd", "app/../../x" → nil; symlink root/link → /tmp, "link/f" → nil; "handoff/00-brief.md" → URL inside root
```
- [ ] **Step 2:** Run: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run: PASS.
- [ ] **Step 5:** Commit `"Add server access guard, session token and path guard"`.

### Task 7: Server core: auth exchange, state, events, static files

**Files:**
- Create: `Sources/DamsonServer/DamsonServer.swift`, `Routes+State.swift`, `DTO.swift`, `Resources/web-placeholder/index.html` (one line: "Damson web UI is coming. The API is running.")
- Modify: `Package.swift` (resources for `DamsonServer`: `.copy("../../Resources/web-placeholder")` or move the folder under `Sources/DamsonServer/Resources`)

**Interfaces:**
- `@MainActor public final class DamsonServer { init(service: DamsonService, port: Int, token: String, webRoot: URL); func start() async throws; func stop() async; var url: URL }`, where `url` = `http://127.0.0.1:<port>/?t=<token>`.
- Middleware order: AccessGuard on every request except `GET /` with a valid `t` query (the exchange), which sets the cookie and answers `303` to `/`. Wrong `t` → 401 page. `forbidden` → 403, `unauthorized` → 401 JSON `{"error": "..."}` for `/api/*`, plain page otherwise.
- `GET /api/state` → `StateDTO { projects, projectLogs: [String: [String]] (last 200 lines each), company, personStatus, personChats, approvals, settings, skills, notice, running: [String] }`.
- `GET /api/events` WebSocket: after upgrade (same guard), send each `ServiceEvent` as one text frame of its JSON; on socket close, end the subscription. Send `{"type":"hello","payload":{"version":1}}` first.
- Static: everything else → file under `webRoot` (via `PathGuard`), falling back to `index.html` for unknown non-`/api` paths (SPA routing).

- [ ] **Step 1: Failing tests** with `HummingbirdTesting` (`.router` mode) and a service over temp files:
```swift
func testTokenExchangeSetsCookieAndRedirects()   // GET /?t=<token> → 303, Set-Cookie contains damson_session=<token>; HttpOnly; SameSite=Strict
func testApiWithoutCookieIs401()                 // GET /api/state → 401
func testApiWithForeignOriginIs403()             // cookie ok, Origin https://evil.test → 403
func testStateReturnsProjects()                  // after createProject, /api/state JSON projects[0].name matches
func testUnknownPathServesIndex()                // GET /projects/abc with cookie → 200, body = placeholder
func testEventsStreamToTwoClients()              // (.live mode) two WS clients; createProject → both receive "project.updated"; close one; publish notice → other still receives
```
- [ ] **Step 2:** Run: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run: PASS.
- [ ] **Step 5:** Commit `"Add local server with auth, state, events and static files"`.

### Task 8: Project endpoints and project files

**Files:** Create `Sources/DamsonServer/Routes+Projects.swift`; extend `DTO.swift`; tests in `ServerTests.swift`.

**Interfaces** (all JSON unless noted; each answers the updated `Project` or `204`; while `service.isRunning(id)` the edit/start routes answer `409 {"error":"The project is running. Stop it first."}`; unknown id → 404):
- `POST /api/projects` multipart: fields `name`, `brief`, `links` (newline-separated), files `pictures[]` (each through `PastedImage`-equivalent shrink: move `PastedImage.prepare(_ data:)` into `DamsonService` as `ImageShrinker.png(from: Data) -> Data?` so both UI and server use it). Request body limit 64 MB.
- `PATCH /api/projects/:id` `{name?, brief?, mode?}`; `DELETE /api/projects/:id`.
- `POST /api/projects/:id/start` `{from?: String, all?: Bool}`; `POST …/stop`; `POST …/gates/:stepID/approve` `{note?, anyway?}`; `…/reject` `{note?}`; `…/reopen`.
- `PUT /api/projects/:id/environments/:name` `EnvSettings`.
- Process edits: `POST /api/projects/:id/process` with `{"op": "<name>", ...args}`, where `op` is one of the `DamsonService` process methods (`addStep, moveStep, removeStep, editStep, connect, reconnect, setEdge, setEdgeLabel, insertStep, duplicateStep, addOutput, renameOutput, editOutput, removeOutput, moveDocument, addInput, removeInput, addStepAgent, removeStepAgent, arrangeSteps, addNote, editNote, removeNote, resetProcess`). `editStep`/`editOutput`/`editNote` take a partial object of the fields the SwiftUI settings panels change. Answer `{project, createdID?}`.
- Examples: `POST /api/projects/:id/examples` multipart `pictures[]`; `DELETE /api/projects/:id/examples/:file`; `PUT /api/projects/:id/links` `{links: [String]}`.
- Files: `GET /api/projects/:id/files/*path` → bytes with content type from extension, via `PathGuard` against the project folder; `GET /api/projects/:id/files` → list of `{path, size, modified}` for `handoff/`, `reports/`, `deploy/`, `environments/` (what the Documents tab shows today).

- [ ] **Step 1: Failing tests:**
```swift
func testCreateProjectMultipartSavesPicturesAndLinks()
func testRenameViaPatch()
func testEditWhileRunningIs409()          // mark running via a test hook `service.testMarkRunning(id)`; POST process addStep → 409
func testFileTraversalIs404()             // GET files/../../etc/passwd, files/%2e%2e/secret, symlink escape → 404
func testServesExamplePicture()           // GET files/handoff/examples/example-01.png → 200 image/png
func testUnknownProjectIs404()
```
- [ ] **Step 2:** Run: FAIL. **Step 3:** Implement. **Step 4:** Run: PASS.
- [ ] **Step 5:** Commit `"Add project API"`.

### Task 9: Company, chat, command, approvals, settings and Mac actions

**Files:** Create `Routes+Company.swift`, `MacActions.swift`; tests in `ServerTests.swift`.

**Interfaces:**
- `POST /api/command` multipart (`text`, `selection` JSON array, `pictures[]`) → `CommandResult`. Returns when the agents have answered; progress arrives as events.
- `POST /api/people/:id/chat` multipart (`text`, `pictures[]`) → `202` immediately; the reply streams as `chat.message` events. `DELETE /api/people/:id/chat`.
- `POST /api/teams` `{name}`; `POST /api/people` `{person: Person, teamID}`; `PUT /api/people/:id` `{person, teamID}`; `DELETE /api/people/:id`; `POST /api/company/standard-agents`.
- `GET /api/skills`; `POST /api/skills/reload`.
- `POST /api/approvals/:id` `{decision: "approve" | "deny"}` (map to `ApprovalDecision` names used in `Tool.swift`).
- `GET /api/settings`; `PUT /api/settings` `DamsonSettings`; `POST /api/settings/local-models`; `POST /api/settings/ollama/refresh`; `POST /api/mcp/reload`.
- Mac actions (`MacActions`, AppKit, main actor): `POST /api/mac/reveal` `{projectID, path?}` → `NSWorkspace.activateFileViewerSelecting`; `POST /api/mac/open` `{projectID, path}` → `NSWorkspace.open`; `POST /api/mac/choose-workspace` → brings app forward, runs `NSOpenPanel` (directories only), saves `settings.workspacePath`, answers `{path}` or `{path: null}` on cancel. Paths through `PathGuard`.

- [ ] **Step 1: Failing tests:**
```swift
func testCommandSelectReturnsSelection()      // text "Select Ayşe" → {handled: true, selection: ["ayse"]}
func testApprovalDecisionResolves()           // pending approval in engine → POST approve → 204, approval.resolved event
func testSettingsRoundTrip()                  // PUT then GET equal
func testMacOpenRejectsOutsidePath()          // path "../../x" → 404 (MacActions not invoked: inject a recording `MacActing` protocol)
```
- [ ] **Step 2:** Run: FAIL. **Step 3:** Implement (`protocol MacActing { reveal(URL); open(URL); chooseFolder() async -> URL? }`, real one in `MacActions.swift`, recording fake in tests). **Step 4:** Run: PASS.
- [ ] **Step 5:** Commit `"Add company, chat, approvals, settings and Mac action API"`.

### Task 10: Start the server in the app

**Files:** Modify `Sources/DamsonApp/main.swift` (or the app entry), `Sources/DamsonUI/MenuBar.swift`, `Sources/DamsonUI/AppModel.swift`, `scripts/make_app.sh` (copy `web-placeholder` → `Damson.app/Contents/Resources/web`; Plan 2 replaces the source with `web/dist`).

**Interfaces:**
- `public enum PortPicker { static func choose(saved: Int?) -> Int }`: returns `saved` if it can bind `127.0.0.1:saved`, else asks the OS for a free port (bind to 0, read it, close).
- On launch `AppModel` creates `DamsonServer(service:port:token:webRoot:)`, starts it, saves the port into settings if it changed, and logs `"Web: http://127.0.0.1:<port>"` to `DebugLog`. Start failure sets `service.notice` and the app keeps running.
- Menu bar: "Open in browser (preview)" opens `server.url`; "Reset browser access" calls `SessionToken.reset()` and restarts the guard with the new token.

- [ ] **Step 1: Failing test:** `testPortPickerAvoidsBusyPort()`: bind a socket on a free port P, `PortPicker.choose(saved: P) != P` and is bindable; `choose(saved: nil)` > 0.
- [ ] **Step 2:** Run: FAIL. **Step 3:** Implement. **Step 4:** `swift test` all green.
- [ ] **Step 5: Manual check:** `./scripts/make_app.sh && open build/Damson.app`; menu → "Open in browser (preview)". Expected: placeholder page loads; then in the browser console `await (await fetch('/api/state')).json()` returns projects; `curl -H 'Host: evil.test' http://127.0.0.1:<port>/api/state` → 403; `curl http://127.0.0.1:<port>/api/state` (no cookie) → 401.
- [ ] **Step 6:** Commit `"Run the local web server from the app"`.
