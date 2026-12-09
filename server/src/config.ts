import path from "node:path";

function intEnv(name: string, fallback: number): number {
  const raw = process.env[name];
  if (!raw) return fallback;
  const value = Number.parseInt(raw, 10);
  return Number.isFinite(value) && value > 0 ? value : fallback;
}

const token = (process.env.MOBILEIDE_TOKEN ?? "").trim();
if (token.length < 16) {
  console.error(
    "MOBILEIDE_TOKEN must be set to at least 16 characters. Generate one with: openssl rand -hex 32"
  );
  process.exit(1);
}

export const config = {
  host: process.env.MOBILEIDE_HOST ?? "0.0.0.0",
  port: intEnv("PORT", 8080),
  token,
  dataDir: path.resolve(process.env.MOBILEIDE_DATA_DIR ?? path.join(process.cwd(), "data")),
  maxBodyBytes: intEnv("MOBILEIDE_MAX_BODY_MB", 8) * 1024 * 1024,
  maxEditableBytes: intEnv("MOBILEIDE_MAX_FILE_MB", 4) * 1024 * 1024,
  commandTimeoutMs: intEnv("MOBILEIDE_COMMAND_TIMEOUT_SECONDS", 60) * 1000,
  shell: process.env.MOBILEIDE_SHELL ?? "/bin/bash",
  execAllow: (process.env.MOBILEIDE_EXEC_ALLOW ?? "ls,cat,pwd,git,node,npm,python3")
    .split(",")
    .map((value) => value.trim())
    .filter(Boolean),
  version: "1.0.0",
  name: "MobileIDE Workspace Server",
};
