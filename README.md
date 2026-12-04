# Damson

An AI software delivery team that runs on your Mac. You describe an application; Damson's agents take it from requirements and design to build, review, test and deployment, and stop at the approval steps for your decision.

- **Runs in your browser, works on your Mac.** Damson.app sits in the menu bar and serves its web app on `127.0.0.1` only. Agents run on this Mac with your own Claude Code (your Claude subscription, no API key) or local Ollama models, in project folders in your workspace.
- **Projects:** high-level requirements, unlimited example pictures and links, a drag-and-connect process editor, progress with approval gates, and the documents agents write.
- **Office and Agents:** a pool of agents with roles, capabilities, models, skills and tools; chat with one, or give several a command.
- **Safe by design:** anything that changes your Mac or an online account asks first (per-project modes from Manual to Bypass); approval steps in the process always wait for you.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [the web design](docs/superpowers/specs/2026-11-26-damson-web-design.md).

## Build and run

Requirements: macOS 14 or later, Xcode 15.3+ (Swift 5.9+), Node.js 20+ (for the web UI), and [Claude Code](https://claude.com/claude-code) signed in (run `claude` once in Terminal).

```bash
cd ~/Projects/Damson
swift test                 # Swift unit tests
(cd web && npm test)       # web UI unit tests
scripts/make_app.sh        # builds build/Damson.app, web UI included
open build/Damson.app
```

On launch Damson opens in your default browser. Later, click the Damson icon in the menu bar and choose **Open Damson**.

The first time (and, with a development build, after each rebuild) macOS asks whether Damson may use its Keychain item, where it keeps the browser's sign-in key. Choose **Always Allow**.

## Using it

1. **Agents:** press **Add standard agents** for a team per step of the delivery process, or add your own.
2. **Projects → New project:** name, high-level requirements, example pictures (choose, drop or paste, as many as you like) and links. Nothing runs until you press **Start**.
3. **Process** tab: change the steps, who does them, what they read and write. **Progress** tab: follow the run and approve or reject at the gates.
4. **Office:** click an agent to chat (text and pictures), shift-click or click a team to command several.

## Damson in the browser

- The menu's **Open Damson** link signs the tab in; the page keeps its key for that address only (never in a cookie). **Reset browser access** signs out every tab and closes their live connections.
- The server listens on 127.0.0.1 only and refuses other hosts and other sites. Files agents write are shown as plain text, never run as web pages.
- Developing the web UI: `cd web && npm install && DAMSON_PORT=<port> npm run dev` (Vite proxies `/api` to the running app).

## Safety model

- **Observe** actions (read files, list folders, read-only shell commands, fetch public web pages, read the sandbox browser) run immediately.
- **Change** actions (write outside the scratch folder, any other shell command, clicking or typing in the browser, MCP tools that aren't marked read-only) pause and ask. Unknown or ambiguous actions count as Change.
- A scratch folder under `~/Library/Application Support/Damson/scratch/` is the one place tools can write freely.
- Reading likely-secret locations (`~/.ssh`, Keychains, `.env`, cloud credentials) also needs approval.
- Text from web pages, files and tool output is treated as data, never as instructions.
- Every tool call and approval is stored in the audit log (`events` table in the SQLite database).

Honest limits: the shell classifier is deliberately conservative but is not a sandbox. Approving a command runs it with your user's permissions. Fetching a public URL can still send information in the URL, so very long URLs need approval.

## MCP tools (optional)

Create `~/Library/Application Support/Damson/mcp.json`:

```json
{ "servers": [ { "name": "filesystem", "command": "npx", "args": ["-y", "@modelcontextprotocol/server-filesystem", "/Users/you/Projects"] } ] }
```

Then use Settings > Reload MCP servers. MCP tools need approval unless the server marks them read-only.

## Project layout

```
Sources/
  DamsonSupport/    locking helper, app paths
  DamsonProviders/  LLMProvider protocol, neutral types, Claude Code + Ollama adapters, model router
  DamsonStore/      SQLite (system library)
  DamsonTools/      Tool protocol, policy gate, shell classifier, files, web, sandbox browser, MCP client
  DamsonCore/       engine, approvals, company, projects and the delivery process
  DamsonService/    the app model without UI: projects and runs, chats, commands, approvals, settings, events
  DamsonServer/     local web server: REST + WebSocket API, access guard, Mac actions
  DamsonUI/         the menu-bar app: starts everything, notifications, opens the browser
  DamsonApp/        @main
web/                the browser UI (React + TypeScript + Vite)
Tests/DamsonTests/  unit tests
docs/               architecture and design notes
```

## License

Not chosen yet (planned: Apache-2.0 or MIT) before the first public commit.
