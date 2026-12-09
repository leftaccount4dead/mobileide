import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import crypto from "node:crypto";

export class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

export interface Project {
  id: string;
  name: string;
  createdAt: string;
  updatedAt: string;
}

export interface TreeEntry {
  name: string;
  path: string;
  isDirectory: boolean;
  size?: number;
  children?: TreeEntry[];
}

const SKIPPED = new Set([
  ".git",
  "node_modules",
  "DerivedData",
  ".build",
  "build",
  "dist",
  ".next",
  ".cache",
  "__pycache__",
  ".venv",
  "venv",
  "Pods",
]);

const PROJECT_ID = /^[a-f0-9-]{8,64}$/i;

export function sanitizeProjectName(raw: unknown): string {
  if (typeof raw !== "string") throw new HttpError(400, "Project name is required.");
  const name = raw.trim();
  if (!name || name.length > 80 || /[/\\:\0]/.test(name) || name === "." || name === "..") {
    throw new HttpError(400, "Project name must be 1-80 characters and cannot contain slashes.");
  }
  return name;
}

export function resolveInside(root: string, relative: string): string {
  if (typeof relative !== "string" || relative.includes("\0")) {
    throw new HttpError(400, "Invalid path.");
  }
  const cleaned = relative.replace(/^\/+/, "");
  const target = path.resolve(root, cleaned);
  const rel = path.relative(root, target);
  if (rel.startsWith("..") || path.isAbsolute(rel)) {
    throw new HttpError(400, "Path is outside the project.");
  }

  // Reject symlinks that escape the project, including ones created inside it.
  const rootReal = fs.realpathSync(root);
  let probe = target;
  while (!fs.existsSync(probe)) {
    const parent = path.dirname(probe);
    if (parent === probe) break;
    probe = parent;
  }
  try {
    const probeReal = fs.realpathSync(probe);
    const probeRel = path.relative(rootReal, probeReal);
    if (probeRel.startsWith("..") || path.isAbsolute(probeRel)) {
      throw new HttpError(400, "Path resolves outside the project.");
    }
  } catch (error) {
    if (error instanceof HttpError) throw error;
  }
  return target;
}

export class ProjectStore {
  private readonly root: string;
  private readonly registryPath: string;
  private projects: Project[] = [];

  constructor(dataDir: string) {
    this.root = path.join(dataDir, "projects");
    this.registryPath = path.join(dataDir, "projects.json");
  }

  async init(): Promise<void> {
    await fsp.mkdir(this.root, { recursive: true });
    try {
      const raw = await fsp.readFile(this.registryPath, "utf8");
      const parsed: unknown = JSON.parse(raw);
      if (Array.isArray(parsed)) {
        this.projects = parsed.filter(
          (item): item is Project =>
            typeof item === "object" &&
            item !== null &&
            typeof (item as Project).id === "string" &&
            typeof (item as Project).name === "string"
        );
      }
    } catch {
      this.projects = [];
      await this.persist();
    }
  }

  list(): Project[] {
    return [...this.projects].sort((a, b) => b.updatedAt.localeCompare(a.updatedAt));
  }

  get(id: string): Project {
    if (!PROJECT_ID.test(id)) throw new HttpError(400, "Invalid project id.");
    const project = this.projects.find((item) => item.id === id);
    if (!project) throw new HttpError(404, "Project not found.");
    return project;
  }

  rootFor(id: string): string {
    this.get(id);
    return path.join(this.root, id);
  }

  async create(rawName: unknown): Promise<Project> {
    const name = sanitizeProjectName(rawName);
    const id = crypto.randomUUID();
    const now = new Date().toISOString();
    const project: Project = { id, name, createdAt: now, updatedAt: now };
    await fsp.mkdir(path.join(this.root, id), { recursive: true });
    this.projects.push(project);
    await this.persist();
    return project;
  }

  async delete(id: string): Promise<void> {
    const project = this.get(id);
    this.projects = this.projects.filter((item) => item.id !== id);
    await this.persist();
    await fsp.rm(path.join(this.root, project.id), { recursive: true, force: true });
  }

  async touch(id: string): Promise<void> {
    const project = this.get(id);
    project.updatedAt = new Date().toISOString();
    await this.persist();
  }

  private async persist(): Promise<void> {
    const temporary = `${this.registryPath}.${process.pid}.tmp`;
    await fsp.writeFile(temporary, JSON.stringify(this.projects, null, 2));
    await fsp.rename(temporary, this.registryPath);
  }
}

export async function readTree(root: string, depth: number, rootName?: string): Promise<TreeEntry> {
  let budget = 6000;

  async function walk(absolute: string, relative: string, remaining: number): Promise<TreeEntry> {
    const stats = await fsp.lstat(absolute).catch(() => null);
    if (!stats) {
      return { name: path.basename(absolute), path: relative, isDirectory: false };
    }
    if (!stats.isDirectory()) {
      return {
        name: path.basename(absolute),
        path: relative,
        isDirectory: false,
        size: stats.size,
      };
    }

    const name = relative === "" ? (rootName ?? path.basename(root)) : path.basename(absolute);
    const children: TreeEntry[] = [];
    if (remaining > 0 && budget > 0 && !stats.isSymbolicLink()) {
      const entries = await fsp.readdir(absolute, { withFileTypes: true }).catch(() => []);
      entries.sort((a, b) => {
        if (a.isDirectory() !== b.isDirectory()) return a.isDirectory() ? -1 : 1;
        return a.name.localeCompare(b.name);
      });
      for (const entry of entries) {
        if (budget <= 0) break;
        if (entry.name === ".DS_Store") continue;
        const childRelative = relative === "" ? entry.name : `${relative}/${entry.name}`;
        if (entry.isDirectory()) {
          budget -= 1;
          if (entry.name === ".git") continue;
          if (SKIPPED.has(entry.name)) {
            children.push({ name: entry.name, path: childRelative, isDirectory: true, children: [] });
            continue;
          }
          children.push(await walk(path.join(absolute, entry.name), childRelative, remaining - 1));
        } else {
          budget -= 1;
          const childStats = await fsp.lstat(path.join(absolute, entry.name)).catch(() => null);
          children.push({
            name: entry.name,
            path: childRelative,
            isDirectory: false,
            size: childStats?.size ?? 0,
          });
        }
      }
    }
    return { name, path: relative, isDirectory: true, children };
  }

  return walk(root, "", Math.max(1, Math.min(depth, 8)));
}

export async function readTextFile(
  root: string,
  relative: string,
  maxBytes: number
): Promise<string> {
  const target = resolveInside(root, relative);
  const stats = await fsp.stat(target).catch(() => null);
  if (!stats || !stats.isFile()) throw new HttpError(404, "File not found.");
  if (stats.size > maxBytes) throw new HttpError(413, "File is too large to edit.");
  const data = await fsp.readFile(target);
  if (data.includes(0)) throw new HttpError(415, "File is binary.");
  return data.toString("utf8");
}

export async function writeTextFile(
  root: string,
  relative: string,
  content: string
): Promise<void> {
  const target = resolveInside(root, relative);
  await fsp.mkdir(path.dirname(target), { recursive: true });
  const temporary = `${target}.${process.pid}.${Date.now()}.tmp`;
  await fsp.writeFile(temporary, content, "utf8");
  await fsp.rename(temporary, target);
}

export async function removePath(root: string, relative: string): Promise<void> {
  if (!relative.trim()) throw new HttpError(400, "Cannot delete the project root.");
  const target = resolveInside(root, relative);
  await fsp.rm(target, { recursive: true, force: true });
}

export async function movePath(root: string, from: string, to: string): Promise<void> {
  const source = resolveInside(root, from);
  const destination = resolveInside(root, to);
  if (fs.existsSync(destination)) throw new HttpError(409, "Destination already exists.");
  await fsp.mkdir(path.dirname(destination), { recursive: true });
  await fsp.rename(source, destination);
}

export async function makeDirectory(root: string, relative: string): Promise<void> {
  const target = resolveInside(root, relative);
  await fsp.mkdir(target, { recursive: true });
}

export interface SearchMatch {
  path: string;
  line: number;
  preview: string;
}

export async function searchProject(
  root: string,
  rawQuery: string,
  maxResults = 200
): Promise<SearchMatch[]> {
  const query = rawQuery.trim().toLowerCase();
  if (!query) return [];
  const results: SearchMatch[] = [];

  async function walk(directory: string, relative: string): Promise<void> {
    if (results.length >= maxResults) return;
    const entries = await fsp.readdir(directory, { withFileTypes: true }).catch(() => []);
    for (const entry of entries) {
      if (results.length >= maxResults) return;
      if (entry.name === ".DS_Store" || entry.name.startsWith(".")) {
        if (entry.name !== ".env.example") continue;
      }
      const childRelative = relative === "" ? entry.name : `${relative}/${entry.name}`;
      const absolute = path.join(directory, entry.name);
      if (entry.isDirectory()) {
        if (SKIPPED.has(entry.name)) continue;
        await walk(absolute, childRelative);
        continue;
      }
      if (!entry.isFile()) continue;
      const stats = await fsp.stat(absolute).catch(() => null);
      if (!stats || stats.size === 0 || stats.size > 800_000) continue;
      const data = await fsp.readFile(absolute).catch(() => null);
      if (!data || data.includes(0)) continue;
      const text = data.toString("utf8").toLowerCase();
      if (!text.includes(query)) continue;
      const lines = data.toString("utf8").split("\n");
      for (let index = 0; index < lines.length; index += 1) {
        const line = lines[index] ?? "";
        if (line.toLowerCase().includes(query)) {
          results.push({
            path: childRelative,
            line: index + 1,
            preview: line.trim().slice(0, 220),
          });
          if (results.length >= maxResults) return;
        }
      }
    }
  }

  await walk(root, "");
  return results;
}
