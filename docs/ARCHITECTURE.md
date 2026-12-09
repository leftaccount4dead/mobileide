# Architecture

MobileIDE is a SwiftUI app with a thin native shell around three independently
testable services: file access, AI agents, and cloud transport.

## Layers

```text
SwiftUI views (Features/)
        │  @Published state, user intents
AppModel ─ stores (Projects, Providers, Settings, Cloud, Terminal, Git)
        │
WorkspaceModel ──── ProjectDataSource ───┬── LocalDataSource ─ ProjectFileStore
        │                                └── CloudDataSource ─ CloudClient
        │
EditorBridge ─ WKWebView ─ CodeMirror 6 (Resources/editor)
        │
AgentModel ─ AIProviderClient ─ your provider
        └ AgentToolbox ─ ChangeStager ─ WorkspaceModel
```

`AppModel` owns the single active workspace. It creates `ProjectFileStore` for a
local project or attaches `CloudClient` for a cloud workspace, then hands both to
`WorkspaceModel` through `ProjectDataSource`. Views never touch the filesystem
directly.

## Project access

Picking a folder through `UIDocumentPickerViewController` returns a
security-scoped URL. `ProjectStore` stores a bookmark in SQLite so the grant
survives relaunches; the original folder is never copied or moved.

`ProjectFileStore`:

- resolves the bookmark and starts security-scoped access;
- validates every path against the project root (`outsideProject` errors);
- reads and writes with `NSFileCoordinator`, so Files/iCloud providers see
  coherent changes;
- enforces a 4 MB editable-file limit and rejects binary files;
- skips `node_modules`, `.git`, build output, and similar directories in trees
  and search.

Imported ZIPs are extracted into `Application Support/MobileIDE/Workspace` and
registered like any other folder. `.git` directories are preserved.

## Editor bridge

`Resources/editor/` is a static CodeMirror 6 bundle built by esbuild. The app
loads `index.html` from the bundle subdirectory `editor` in a `WKWebView`.

Messages are JSON:

- native → web: `window.MobileIDE.receive(json)` with `load`, `command`,
  `settings`, `theme`, `goto`;
- web → native: `window.webkit.messageHandlers.editor.postMessage(json)` with
  ready, content, cursor, dirty, and command results.

Autosave is native: the web view reports content changes, `WorkspaceModel`
debounces writes, and explicit save flushes the bridge first.

## AI providers

There is no bundled AI subscription. `AIProvider` describes an OpenAI- or
Anthropic-compatible endpoint: base URL, model, key, extra headers, temperature,
and context limit. `AIProviderClient` shapes requests for each format, supports
tool calling, model listing, and a cheap connection test.

Keys are written to the Keychain through `Keychain.swift`. They are never placed
in SQLite, logs, error messages, or chat history. Token usage from responses is
converted to an estimated cost using per-million input/output prices stored with
the provider.

## Agent loop

`AgentModel` runs a bounded tool loop:

1. Build context from the chat, file tree, and recent changes.
2. Ask the provider for either text or tool calls.
3. For reads/searches, execute immediately according to permissions.
4. For writes/deletes, stage a `FileChange` and ask for approval if configured.
5. Apply approved changes to the workspace, refresh tabs, and continue.
6. Stop at `agentMaxSteps` or when the model returns a final answer.

`AgentToolbox` limits paths with `AgentPath.normalize`: no absolute paths, no
`..`, and no `.git` access. `ChangeStager` keeps before/after content so the diff
sheet can accept or reject each file.

## Git

Local repositories use libgit2 through the `GitKit` Swift package. MobileIDE
opens an existing repository or initializes one, reads status and history,
stages files, and creates commits. It does not attempt credentialed network
operations on device.

Cloud workspaces send whitelisted git arguments to the companion server, which
runs the real `git` binary in the project directory. That is also where pull and
push happen.

## Cloud workspaces

`CloudClient` speaks JSON over HTTPS with a bearer token. The contract is:

```text
GET    /api/health
GET    /api/projects
POST   /api/projects
DELETE /api/projects/:id
GET    /api/projects/:id/tree?depth=4
GET    /api/projects/:id/file?path=...
PUT    /api/projects/:id/file
DELETE /api/projects/:id/file?path=...
POST   /api/projects/:id/directory
POST   /api/projects/:id/move
GET    /api/projects/:id/search?q=...
POST   /api/projects/:id/git
POST   /api/projects/:id/exec
WS     /api/projects/:id/terminal?token=...
```

The terminal is a WebSocket carrying JSON `{type: "input", data: "..."}` and
`{type: "output", data: "..."}` frames over a PTY. The server is expected to run
behind TLS, preferably on a private network or VPN.

## Persistence

| Data | Store |
| --- | --- |
| Projects, providers, chats, messages | SQLite (`Repositories.swift`) |
| Provider keys, cloud tokens | iOS Keychain |
| Editor/agent preferences | `UserDefaults` JSON |
| Imported project files | App Support `Workspace/` |
| User-picked project files | Original folder + security-scoped bookmark |

## Failure behavior

- If the SQLite database cannot open, the app falls back to an in-memory
  database so the current session still works; the error is surfaced.
- If a cloud workspace is unreachable, file operations throw a clear offline
  error instead of silently editing a stale copy.
- If the agent's provider fails, the failure is shown in the chat and the turn
  stops; staged changes are never applied implicitly.
