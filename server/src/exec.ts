import { spawn } from "node:child_process";
import { HttpError } from "./store.js";

export interface CommandResult {
  stdout: string;
  stderr: string;
  code: number;
}

const GIT_SUBCOMMANDS = new Set([
  "status",
  "log",
  "diff",
  "show",
  "add",
  "commit",
  "branch",
  "checkout",
  "switch",
  "restore",
  "reset",
  "stash",
  "remote",
  "fetch",
  "pull",
  "push",
  "rev-parse",
  "init",
  "clone",
  "ls-files",
  "tag",
  "merge",
  "rebase",
]);

const FORBIDDEN_GIT_ARGUMENTS = new Set([
  "-c",
  "--exec-path",
  "--upload-pack",
  "--receive-pack",
  "--config",
  "--git-dir",
  "--work-tree",
  "--namespace",
  "-C",
]);

function truncate(value: string, limit = 2_000_000): string {
  if (value.length <= limit) return value;
  return `${value.slice(0, limit)}\n… output truncated by MobileIDE server`;
}

export function runProcess(
  command: string,
  args: string[],
  cwd: string,
  timeoutMs: number,
  extraEnv: NodeJS.ProcessEnv = {}
): Promise<CommandResult> {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, {
      cwd,
      shell: false,
      env: { ...process.env, ...extraEnv, GIT_TERMINAL_PROMPT: "0" },
      stdio: ["ignore", "pipe", "pipe"],
    });
    let stdout = "";
    let stderr = "";
    let settled = false;
    const timer = setTimeout(() => {
      if (settled) return;
      child.kill("SIGKILL");
      settled = true;
      reject(new HttpError(504, `${command} timed out after ${Math.round(timeoutMs / 1000)}s.`));
    }, timeoutMs);

    child.stdout.on("data", (chunk: Buffer) => {
      if (stdout.length < 2_100_000) stdout += chunk.toString("utf8");
    });
    child.stderr.on("data", (chunk: Buffer) => {
      if (stderr.length < 2_100_000) stderr += chunk.toString("utf8");
    });
    child.on("error", (error) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      reject(new HttpError(500, `Could not run ${command}: ${error.message}`));
    });
    child.on("close", (code) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve({ stdout: truncate(stdout), stderr: truncate(stderr), code: code ?? 1 });
    });
  });
}

export async function runGit(
  root: string,
  rawArguments: unknown,
  timeoutMs: number
): Promise<CommandResult> {
  if (!Array.isArray(rawArguments) || rawArguments.length === 0) {
    throw new HttpError(400, "Git arguments are required.");
  }
  const args: string[] = [];
  for (const value of rawArguments) {
    if (typeof value !== "string" || value.includes("\0")) {
      throw new HttpError(400, "Invalid git argument.");
    }
    if (FORBIDDEN_GIT_ARGUMENTS.has(value)) {
      throw new HttpError(403, `Git argument not allowed: ${value}`);
    }
    args.push(value);
  }
  const subcommand = args[0];
  if (!subcommand || !GIT_SUBCOMMANDS.has(subcommand)) {
    throw new HttpError(403, `Git subcommand not allowed: ${subcommand ?? ""}`);
  }
  return runProcess("git", args, root, timeoutMs);
}

export function tokenizeCommand(raw: string): string[] {
  const tokens: string[] = [];
  let current = "";
  let single = false;
  let double = false;
  for (const character of raw) {
    if (character === "\0") throw new HttpError(400, "Invalid command.");
    if (character === "'" && !double) {
      single = !single;
      continue;
    }
    if (character === '"' && !single) {
      double = !double;
      continue;
    }
    if (/\s/.test(character) && !single && !double) {
      if (current) {
        tokens.push(current);
        current = "";
      }
      continue;
    }
    current += character;
  }
  if (current) tokens.push(current);
  return tokens;
}

export async function runWhitelisted(
  root: string,
  rawCommand: unknown,
  allow: string[],
  timeoutMs: number
): Promise<CommandResult> {
  if (typeof rawCommand !== "string" || !rawCommand.trim()) {
    throw new HttpError(400, "Command is required.");
  }
  const tokens = tokenizeCommand(rawCommand);
  const executable = tokens[0];
  if (!executable) throw new HttpError(400, "Command is required.");
  const binary = executable.includes("/") ? executable.split("/").pop()! : executable;
  if (!allow.includes(binary)) {
    throw new HttpError(403, `Command not allowed: ${binary}`);
  }
  return runProcess(executable, tokens.slice(1), root, timeoutMs);
}
