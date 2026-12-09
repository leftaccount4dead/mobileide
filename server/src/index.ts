import http from "node:http";
import crypto from "node:crypto";
import { URL } from "node:url";
import { WebSocketServer, WebSocket } from "ws";
import * as pty from "node-pty";

import { config } from "./config.js";
import {
  HttpError,
  ProjectStore,
  makeDirectory,
  movePath,
  readTextFile,
  readTree,
  removePath,
  resolveInside,
  searchProject,
  writeTextFile,
} from "./store.js";
import { runGit, runWhitelisted } from "./exec.js";

const store = new ProjectStore(config.dataDir);
const clients = new Set<WebSocket>();

function sendJson(response: http.ServerResponse, status: number, body: unknown): void {
  const data = Buffer.from(JSON.stringify(body));
  response.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": data.length,
    "Cache-Control": "no-store",
  });
  response.end(data);
}

function authorized(request: http.IncomingMessage, url: URL): boolean {
  const header = request.headers.authorization;
  let presented = "";
  if (typeof header === "string" && header.toLowerCase().startsWith("bearer ")) {
    presented = header.slice(7).trim();
  }
  if (!presented) {
    presented = (url.searchParams.get("token") ?? "").trim();
  }
  const expected = Buffer.from(config.token);
  const actual = Buffer.from(presented);
  return actual.length === expected.length && crypto.timingSafeEqual(actual, expected);
}

async function readBody(request: http.IncomingMessage): Promise<Buffer> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of request) {
    const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    size += buffer.length;
    if (size > config.maxBodyBytes) {
      throw new HttpError(413, "Request body is too large.");
    }
    chunks.push(buffer);
  }
  return Buffer.concat(chunks);
}

async function readJson(request: http.IncomingMessage): Promise<Record<string, unknown>> {
  const body = await readBody(request);
  if (body.length === 0) return {};
  try {
    const parsed: unknown = JSON.parse(body.toString("utf8"));
    if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
      throw new HttpError(400, "Expected a JSON object.");
    }
    return parsed as Record<string, unknown>;
  } catch (error) {
    if (error instanceof HttpError) throw error;
    throw new HttpError(400, "Invalid JSON body.");
  }
}

function queryPath(url: URL): string {
  return url.searchParams.get("path") ?? "";
}

function summary(project: { id: string; name: string; updatedAt: string }) {
  return {
    id: project.id,
    name: project.name,
    updatedAt: Date.parse(project.updatedAt) || undefined,
  };
}

async function handle(request: http.IncomingMessage, response: http.ServerResponse): Promise<void> {
  const url = new URL(request.url ?? "/", "http://localhost");
  const pathname = url.pathname.replace(/\/+$/, "") || "/";
  const method = request.method ?? "GET";

  if (!authorized(request, url)) {
    sendJson(response, 401, { error: "Unauthorized" });
    return;
  }

  if (method === "GET" && pathname === "/api/health") {
    sendJson(response, 200, {
      name: config.name,
      version: config.version,
      projects: store.list().length,
    });
    return;
  }

  if (method === "GET" && pathname === "/api/projects") {
    sendJson(response, 200, { projects: store.list().map(summary) });
    return;
  }

  if (method === "POST" && pathname === "/api/projects") {
    const body = await readJson(request);
    const project = await store.create(body.name);
    sendJson(response, 201, { project: summary(project) });
    return;
  }

  const projectMatch = pathname.match(/^\/api\/projects\/([a-f0-9-]{8,64})$/i);
  if (method === "DELETE" && projectMatch?.[1]) {
    await store.delete(projectMatch[1]);
    sendJson(response, 200, { ok: true });
    return;
  }

  const subMatch = pathname.match(
    /^\/api\/projects\/([a-f0-9-]{8,64})\/(tree|file|directory|move|search|git|exec)$/i
  );
  if (subMatch?.[1] && subMatch[2]) {
    const projectID = subMatch[1]!;
    const action = subMatch[2]!;
    const root = store.rootFor(projectID);
    switch (action) {
      case "tree": {
        if (method !== "GET") throw new HttpError(405, "Use GET for tree.");
        const depth = Number.parseInt(url.searchParams.get("depth") ?? "4", 10);
        const project = store.get(projectID);
        sendJson(response, 200, {
          tree: await readTree(root, Number.isFinite(depth) ? depth : 4, project.name),
        });
        return;
      }
      case "file": {
        const relative = queryPath(url);
        if (method === "GET") {
          const text = await readTextFile(root, relative, config.maxEditableBytes);
          response.writeHead(200, {
            "Content-Type": "text/plain; charset=utf-8",
            "Cache-Control": "no-store",
          });
          response.end(text);
          return;
        }
        if (method === "PUT") {
          const body = await readBody(request);
          if (body.length > config.maxEditableBytes) throw new HttpError(413, "File is too large.");
          await writeTextFile(root, relative, body.toString("utf8"));
          await store.touch(projectID);
          sendJson(response, 200, { ok: true });
          return;
        }
        if (method === "DELETE") {
          await removePath(root, relative);
          await store.touch(projectID);
          sendJson(response, 200, { ok: true });
          return;
        }
        throw new HttpError(405, "Unsupported method for file.");
      }
      case "directory": {
        if (method !== "POST") throw new HttpError(405, "Use POST for directory.");
        const body = await readJson(request);
        if (typeof body.path !== "string") throw new HttpError(400, "path is required.");
        await makeDirectory(root, body.path);
        await store.touch(projectID);
        sendJson(response, 200, { ok: true });
        return;
      }
      case "move": {
        if (method !== "POST") throw new HttpError(405, "Use POST for move.");
        const body = await readJson(request);
        if (typeof body.from !== "string" || typeof body.to !== "string") {
          throw new HttpError(400, "from and to are required.");
        }
        await movePath(root, body.from, body.to);
        await store.touch(projectID);
        sendJson(response, 200, { ok: true });
        return;
      }
      case "search": {
        if (method !== "GET") throw new HttpError(405, "Use GET for search.");
        const matches = await searchProject(root, url.searchParams.get("q") ?? "");
        sendJson(response, 200, { matches });
        return;
      }
      case "git": {
        if (method !== "POST") throw new HttpError(405, "Use POST for git.");
        const body = await readJson(request);
        const result = await runGit(root, body.arguments, config.commandTimeoutMs);
        sendJson(response, 200, result);
        return;
      }
      case "exec": {
        if (method !== "POST") throw new HttpError(405, "Use POST for exec.");
        const body = await readJson(request);
        const result = await runWhitelisted(
          root,
          body.command,
          config.execAllow,
          config.commandTimeoutMs
        );
        sendJson(response, 200, result);
        return;
      }
      default:
        throw new HttpError(404, "Not found.");
    }
  }

  sendJson(response, 404, { error: "Not found" });
}

const server = http.createServer((request, response) => {
  handle(request, response).catch((error: unknown) => {
    if (error instanceof HttpError) {
      sendJson(response, error.status, { error: error.message });
    } else {
      const message = error instanceof Error ? error.message : "Internal error";
      console.error("request failed:", message);
      sendJson(response, 500, { error: "Internal server error" });
    }
  });
});

const wss = new WebSocketServer({ noServer: true });

function startTerminal(socket: WebSocket, root: string): void {
  clients.add(socket);
  let terminal: pty.IPty;
  try {
    terminal = pty.spawn(config.shell, ["-l"], {
      name: "xterm-256color",
      cols: 100,
      rows: 30,
      cwd: root,
      env: {
        ...process.env,
        TERM: "xterm-256color",
        COLORTERM: "truecolor",
        PWD: root,
      },
    });
  } catch (error) {
    socket.send(
      JSON.stringify({
        type: "output",
        data: `Could not start shell: ${error instanceof Error ? error.message : "unknown error"}\r\n`,
      })
    );
    socket.close();
    return;
  }

  const send = (payload: unknown): void => {
    if (socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify(payload));
  };

  terminal.onData((data) => send({ type: "output", data }));
  terminal.onExit(({ exitCode }) => {
    send({ type: "output", data: `\r\n[process exited with code ${exitCode}]\r\n` });
    socket.close();
  });

  socket.on("message", (raw) => {
    let message: { type?: string; data?: string; cols?: number; rows?: number };
    try {
      message = JSON.parse(raw.toString()) as typeof message;
    } catch {
      return;
    }
    if (message.type === "input" && typeof message.data === "string") {
      terminal.write(message.data);
    } else if (message.type === "resize" && typeof message.cols === "number" && typeof message.rows === "number") {
      terminal.resize(Math.max(10, message.cols), Math.max(5, message.rows));
    }
  });

  socket.on("close", () => {
    clients.delete(socket);
    try {
      terminal.kill();
    } catch {
      // already gone
    }
  });

  socket.on("error", () => {
    clients.delete(socket);
  });
}

server.on("upgrade", (request, socket, head) => {
  const url = new URL(request.url ?? "/", "http://localhost");
  const match = url.pathname.match(/^\/api\/projects\/([a-f0-9-]{8,64})\/terminal$/i);
  if (!match?.[1] || !authorized(request, url)) {
    socket.write("HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n");
    socket.destroy();
    return;
  }
  let root: string;
  try {
    root = store.rootFor(match[1]);
    resolveInside(root, "");
  } catch {
    socket.write("HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n");
    socket.destroy();
    return;
  }
  wss.handleUpgrade(request, socket, head, (webSocket) => {
    startTerminal(webSocket, root);
  });
});

setInterval(() => {
  for (const client of clients) {
    if (client.readyState === WebSocket.OPEN) client.ping();
  }
}, 30_000).unref();

async function main(): Promise<void> {
  await store.init();
  server.listen(config.port, config.host, () => {
    console.log(`${config.name} ${config.version} listening on ${config.host}:${config.port}`);
    console.log(`Data directory: ${config.dataDir}`);
    console.log(`Allowed exec binaries: ${config.execAllow.join(", ")}`);
  });
}

main().catch((error) => {
  console.error("Failed to start:", error);
  process.exit(1);
});
