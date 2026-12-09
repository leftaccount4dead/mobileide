# MobileIDE workspace server

Companion server for MobileIDE's cloud mode. It gives the app real project
folders, a real `git` binary, and a persistent PTY shell — things iOS cannot run
locally.

The app still works entirely offline without this server, in local mode.

## Security first

This server is a remote file system and shell. Treat the token like an SSH key.

- Generate a long token: `openssl rand -hex 32`.
- Put it behind TLS. The app accepts `http://` for a local test but production
  should use a reverse proxy with a trusted certificate (Caddy, nginx, Traefik).
- Prefer a private network or VPN. Do not expose the port to the open internet
  without TLS and firewall rules.
- The terminal is a real login shell as the container user. `/exec` is limited
  to `MOBILEIDE_EXEC_ALLOW`; the terminal is not.

## Run with Docker

```bash
cd server
cp .env.example .env
# edit .env and set MOBILEIDE_TOKEN
docker compose up -d --build
curl -H "Authorization: Bearer $MOBILEIDE_TOKEN" http://localhost:8080/api/health
```

Data lives in the `mobileide-data` volume. Back it up like any project folder.

## Run without Docker

Requires Node.js 20+, `git`, and a POSIX shell.

```bash
cd server
npm install
npm run build
MOBILEIDE_TOKEN="$(openssl rand -hex 32)" \
MOBILEIDE_DATA_DIR="$PWD/data" \
PORT=8080 npm start
```

## Connect from MobileIDE

1. Open **Settings → Cloud workspace**.
2. Add the server URL, for example `https://ide.example.com`.
3. Paste the same `MOBILEIDE_TOKEN`.
4. The app calls `/api/health`; a successful check shows the server version and
   project count.
5. Create a cloud project from the same screen, then open it.

The app stores the token in the iOS Keychain, not in project files.

## Git credentials

The server runs `git` as its own user. For private repositories:

- mount an SSH key and configure `GIT_SSH_COMMAND`, or
- use an HTTPS credential helper / `GIT_ASKPASS` in the container.

Do not bake credentials into the image or this repository. `GIT_TERMINAL_PROMPT`
is forced to `0`, so a push that needs interactive credentials fails instead of
hanging.

## API

All routes require `Authorization: Bearer <token>`.

| Method | Path | Purpose |
| --- | --- | --- |
| GET | `/api/health` | Name, version, project count |
| GET | `/api/projects` | List projects |
| POST | `/api/projects` | Create `{ "name": "..." }` |
| DELETE | `/api/projects/:id` | Delete a project and its folder |
| GET | `/api/projects/:id/tree?depth=4` | Nested file tree |
| GET | `/api/projects/:id/file?path=...` | Read UTF-8 text |
| PUT | `/api/projects/:id/file?path=...` | Write raw text body |
| DELETE | `/api/projects/:id/file?path=...` | Delete a file or folder |
| POST | `/api/projects/:id/directory` | Create `{ "path": "..." }` |
| POST | `/api/projects/:id/move` | Move `{ "from": "...", "to": "..." }` |
| GET | `/api/projects/:id/search?q=...` | Search up to 200 hits |
| POST | `/api/projects/:id/git` | Whitelisted `{ "arguments": ["status"] }` |
| POST | `/api/projects/:id/exec` | Whitelisted `{ "command": "ls -la" }` |
| WS | `/api/projects/:id/terminal` | PTY frames |

WebSocket messages:

```json
{ "type": "input", "data": "npm test\n" }
{ "type": "resize", "cols": 100, "rows": 30 }
```

Server output:

```json
{ "type": "output", "data": "..." }
```

The WebSocket requires the bearer token. MobileIDE sends it in the
`Authorization` header; `?token=` is accepted as a fallback for tools that
cannot set headers.

## Limits

- Editable files are capped at 4 MB by default.
- Request bodies are capped at 8 MB by default.
- Command timeouts default to 60 seconds.
- Git runs real subcommands but rejects config-injection flags such as `-c`,
  `--exec-path`, `--upload-pack`, `--git-dir`, and `--work-tree`.
- The server is single-node. There is no multi-user isolation: one token grants
  access to all projects.
