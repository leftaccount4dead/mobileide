# Cloud workspaces

MobileIDE has two workspace modes.

| Mode | Files | Shell | When to use |
| --- | --- | --- | --- |
| Local | A folder you pick in Files, or an imported ZIP | Sandboxed file interpreter | Editing, light Git, offline work |
| Cloud | A project folder on your own server | Real PTY shell, real `git`, compilers | Builds, servers, package managers, private repos |

Local mode is the default and never requires an account. Cloud mode is optional
and requires you to run [`server/`](../server/README.md).

## Why a server?

iOS can execute the app's own code, but it cannot run `node`, `python`, a C
compiler, or a project's build scripts from a user folder. A cloud workspace
moves those operations to a machine you control. The iPhone becomes the editor
and the terminal client; the server runs the commands.

## Set up the server

Follow [`server/README.md`](../server/README.md). The short version:

```bash
cd server
cp .env.example .env         # set MOBILEIDE_TOKEN
docker compose up -d --build
```

Put the server behind TLS before using it outside a trusted network.

## Connect the app

1. **Settings → Cloud workspace**.
2. Enter the server URL, a display name, and the token from `.env`.
3. MobileIDE calls `/api/health` and stores the token in the Keychain.
4. Create a cloud project, or open an existing one. Cloud projects appear next
   to local projects.

When a cloud project is open:

- the file tree and searches come from the server;
- Git runs on the server, including pull/push with the server's credentials;
- the terminal is a WebSocket PTY, so interactive programs work;
- every write goes to the server immediately; there is no offline cache.

## Network and TLS

- Production: terminate TLS with Caddy, nginx, or Traefik. The app accepts a
  valid HTTPS URL.
- Local testing: plain `http://192.168.x.x:8080` works on the same LAN. The app
  has App Transport Security exceptions only for local networking.
- Prefer Tailscale/WireGuard or a firewall allowlist over exposing port 8080.

## Security boundaries

- One bearer token grants access to every project on that server. Use a unique
  token per person/server.
- The PTY is a real shell as the container user. Anyone with the token can run
  anything that user can run.
- `/exec` is restricted to `MOBILEIDE_EXEC_ALLOW`, but that is not a sandbox for
  the PTY.
- Paths are resolved inside each project root; `..`, absolute paths, NUL bytes,
  and symlink escapes are rejected.
- Git rejects config-injection flags (`-c`, `--exec-path`, `--upload-pack`,
  `--git-dir`, `--work-tree`).

## Backup

Projects live in the server's data volume (`/data/projects`). Back up that
volume, and back up `projects.json`. There is no built-in snapshot feature.

## Limitations

- No multi-user accounts, quotas, or per-project permissions.
- No collaborative editing.
- The server must stay reachable while a cloud project is open.
- A cloud project cannot be edited offline; the app shows an explicit offline
  error instead of editing stale data.
