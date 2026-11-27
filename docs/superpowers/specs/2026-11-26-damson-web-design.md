# Damson in the browser: design

Date: 2026-11-26 · Status: draft for approval

## 1. Intent

People should use Damson from a web browser instead of the native SwiftUI windows. Agents keep running on the user's own Mac with the user's own Claude Code (the `claude` CLI and its sign-in), working in project folders on that Mac. Voice is removed; talking to agents is text chat (with pictures).

Why: a browser UI is easier to use, share and evolve than a native-only app, and it is the first step towards reaching Damson from other devices later. The user has accepted that every screen is rebuilt.

## 2. Goals, non-goals, anti-goals

Goals
- Every current page works in the browser: Office (people, teams, chat with an agent, floor plan), Projects (overview with requirements and examples, process editor, progress, documents), Agents, Settings, approvals.
- Same engine, same data: existing company, projects, settings and project folders keep working with no migration step for the user.
- Live updates: step progress, logs, agent status, chat replies and approval requests appear without reloading.
- Text chat with an agent, including pasted / dropped / chosen pictures.

Non-goals (for now)
- Windows or Linux. Mac only.
- Reaching Damson from another device (phone, other computer). The server listens on 127.0.0.1 only. (Approach B later builds on this server.)
- Multi-user, accounts, hosting, billing.
- Browser extensions (Claude in Chrome or others).
- Voice of any kind (wake word, speech-to-text, text-to-speech, push-to-talk hotkeys).

Anti-goals (failure even if it "works")
- Any web page or other local program can drive Damson and run commands on the Mac. The server must reject requests that are not from the Damson UI.
- Agents behave differently than in the native app (different prompts, policies or approval rules).
- Users lose existing projects, company setup or settings.

## 3. Constraints

- The engine is Swift and stays Swift (DamsonSupport, DamsonProviders, DamsonStore, DamsonTools, DamsonCore have no SwiftUI). macOS 14+.
- Agents run through `ClaudeCodeProvider` (spawns the `claude` CLI) and optionally Ollama. Both stay as they are.
- Much orchestration currently lives in the UI layer: `AppModel`, `AppModel+Projects` (project run loop, gates, examples, rename), `AppModel+Company` (agent chat, teams). It must move into a UI-free layer before a server can use it.
- Tools that need macOS stay: Keychain, the in-app WKWebView browser tool, Terminal via AppleScript. These need a running AppKit app (main run loop), so the server process is still an `.app`.
- Data stays where it is today: `~/Library/Application Support/Damson/…` (company, projects, settings, SQLite) and the user's workspace folder for project files.

## 4. Approaches considered

A. **Local server opened at localhost (chosen).** Damson runs on the Mac as a menu-bar app hosting an HTTP + WebSocket server on 127.0.0.1; the browser opens it. Least work, no accounts, no new exposure beyond the local machine. Trade-off: the browser must be on the same Mac.

B. Hosted website + local connector. Works from any device, but needs hosting, accounts, a relay and serious security work. Deferred; A's server API is designed so a connector can later forward it.

C. Fully hosted, Claude Code in the cloud. Not "the user's Claude Code"; we would pay for usage and host users' code. Rejected.

Picked by the user: A, Mac only.

## 5. Design

### 5.1 Shape

```
Browser tab (React app)  ──HTTP (REST) + WebSocket──▶  Damson.app (menu bar, no windows)
                                                       ├─ DamsonServer   (HTTP/WS, auth, static files)
                                                       ├─ DamsonService  (headless app model: was AppModel)
                                                       └─ DamsonCore / Tools / Providers / Store (unchanged)
                                                                 └─ spawns `claude` CLI, works in project folders
```

### 5.2 Swift side

- **New module `DamsonService`** (no SwiftUI/AppKit UI imports): the headless app model. Move here from `DamsonUI`: company, people, teams, person status, agent chats, projects and the project run loop (start/stop/approve/reject gates, step running, logs, examples, rename, environments, modes), approvals, settings, skills, MCP log, Ollama models, notices. It is an `@MainActor` observable object that publishes **change events** (see 5.4) instead of SwiftUI bindings. Logic is moved, not rewritten; behaviour (prompts, policies, gates) must stay identical.
- **New module `DamsonServer`**: HTTP + WebSocket on 127.0.0.1 using **Hummingbird 2** (SwiftNIO; small, async/await, has WebSocket support). Serves the built web UI as static files from the app bundle, the REST API, and one WebSocket for events.
- **`DamsonApp`** becomes a menu-bar-only app (`LSUIElement`): starts the service and server, menu items "Open Damson" (opens the browser at the tokenised URL, see 5.5), "Copy link", status line, "Quit". On launch it opens the browser once.
- **Removed:** `DamsonVoice` module, voice settings, hot keys, conversation controller, speaking replies; all SwiftUI views once the web UI reaches parity (see 6).
- **Notifications:** keep macOS notifications for approvals and finished/failed steps (they work from a menu-bar app), and also push them to the browser.

### 5.3 Web side

- **React + TypeScript + Vite**, in `web/` at the repo root. Build output copied into the app bundle by `scripts/make_app.sh`. No server-side rendering.
- Routing: `/office`, `/projects/:id/(overview|process|progress)`, `/agents`, `/settings`.
- State: a small store (Zustand) filled by REST on load and kept current by WebSocket events.
- **Process editor:** React Flow (`@xyflow/react`) for steps, edges, loops, documents and inputs; the step settings panel as a side panel.
- **Office floor plan:** SVG drawn from the same layout data the SwiftUI `FloorPlanView` uses.
- **Chat:** text box with paste / drop / file-chooser pictures (shrunk client-side to 1568 px longest side, PNG, like `PastedImage`), streamed replies, tool lines.
- Visual style follows the current app (Theme colours, light and dark).

### 5.4 API

REST (JSON) for reads and commands, all under `/api`, for example:
- `GET /api/state` (company, projects summary, settings, approvals, statuses): one snapshot on load.
- Projects: `POST /api/projects` (name, brief, pictures as multipart, links), `PATCH /api/projects/:id` (rename, brief, mode, environments), `POST /api/projects/:id/start|stop|gates/:step/approve|reject`, process edits, `GET /api/projects/:id/files/*path` (documents, example pictures), example add/remove, links.
- Company: people, teams, skills, tools; `POST /api/people/:id/chat` (text + pictures).
- Approvals: `POST /api/approvals/:id` (approve / deny).
- Settings: `GET/PUT /api/settings`.

WebSocket `/api/events`: server → browser JSON events `{type, payload}`: `project.updated`, `project.log`, `person.status`, `chat.delta`, `chat.message`, `approval.requested`, `approval.resolved`, `settings.updated`, `notice`. The browser never sends commands over the socket (commands are REST), which keeps one path for auth and validation.

Exact endpoint list is the builder's to finish from the service's public methods.

### 5.5 Security (the server can run commands on the Mac)

- Bind to 127.0.0.1 only; random free port on first launch, remembered.
- **Session token:** a random 256-bit token, stored in Keychain. "Open Damson" opens `http://127.0.0.1:<port>/?t=<token>`; the page stores it in `localStorage` (scoped to this port) and removes it from the address bar. Every API request sends `Authorization: Bearer <token>`; the WebSocket asks for subprotocols `damson, auth.<token>`. No cookie is used: browsers send localhost cookies to every port, including dev servers that agents start. (Changed after the final review of Plan 1.) The UI's own static files load without the token; Host and Origin are still checked.
- **Agent-written project files** are served with `Content-Security-Policy: sandbox` and `nosniff`, and HTML/SVG/XML/JS/CSS as plain text, so a file an agent wrote can never run script on Damson's origin.
- Reject requests whose `Host` is not `127.0.0.1:<port>` or `localhost:<port>` (DNS rebinding) and whose `Origin` (when present) is not the same origin (CSRF, other local sites). No CORS.
- File endpoints only serve paths inside a project folder (resolve and check the real path).
- Tool approvals keep going through the existing policy gate; the browser only answers them.

### 5.6 Data and compatibility

Same files and formats as today (`Company.load/save`, `ProjectStore`, `DamsonSettings`, SQLite). Voice-only settings are ignored when read and dropped when saved. Old and new versions must not run at the same time (one app bundle, so naturally true).

### 5.7 Decisions settled after review (builder's questions)

- **Office command box stays**, not only one-to-one chat. `runCompanyCommand` keeps its behaviour: addressing people or teams by name, several people at once, and answering a waiting approval by typed words (`resolveApprovalByWords`). It becomes `POST /api/command` with `{text, pictures, selection}`.
- **Where state lives:** chat history (`personChats`), person status, projects, approvals and logs live in `DamsonService`, so all tabs see the same data. The people selection and the open chat are per browser tab and are sent with each command.
- **Mac-side actions** ("Show in Finder", "Open file", "Open reports", choosing the workspace folder) become endpoints that make the Mac app do it (`NSWorkspace`, `NSOpenPanel` brought to front). Documents and example pictures can also be viewed in the browser. These endpoints need the same session cookie and only accept paths inside a project folder or the workspace.
- **Rollout steps 2 and 3 are internal.** The SwiftUI windows stay until step 4 and are not kept in sync with the web UI. Users get one front end at a time.
- **Session token:** kept in Keychain across launches, so open tabs keep working after a restart. The menu has "Reset browser access", which makes a new token, signs out all tabs and closes their live-event sockets.
- **Notifications** only open the browser at the approval. Approvals are answered in the web UI (or by typed words in the command box), not from the notification. A tool approval with no tab open waits, as it does today.
- The uncommitted examples work (pictures and links) is committed before extraction starts and is part of what moves into `DamsonService`.

## 6. Rollout

1. Extract `DamsonService` from `AppModel*`; the SwiftUI app uses it unchanged in behaviour (tests stay green).
2. Add `DamsonServer` with auth, `/api/state`, events, and the project endpoints; Projects pages in the web UI.
3. Office + chat, Agents, Settings, approvals in the web UI.
4. Parity check against the native app, then remove SwiftUI windows and `DamsonVoice`; app becomes menu-bar only.

## 7. Left to the builder

Exact endpoint names and payloads, the event list beyond 5.4, component structure, CSS approach, test tooling for the web app (suggest Vitest + Playwright), Hummingbird version pin, how the static files are embedded.

## 8. Revisit later

- Approach B (connector + hosted UI) for remote and phone access.
- Replacing the WKWebView browser tool and AppleScript Terminal if Windows/Linux become goals.
- A headless mode (no menu bar) if Damson should run as a background service.
