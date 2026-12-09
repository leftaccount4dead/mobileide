import { build } from "esbuild";
import { mkdirSync, copyFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const outDir = join(here, "..", "..", "MobileIDE", "Resources", "editor");
mkdirSync(outDir, { recursive: true });

const watch = process.argv.includes("--watch");

const options = {
  entryPoints: [join(here, "src", "editor.js")],
  bundle: true,
  minify: !watch,
  sourcemap: false,
  format: "iife",
  target: ["safari15"],
  outfile: join(outDir, "editor.js"),
  legalComments: "none",
  logLevel: "info",
};

await build(options);
copyFileSync(join(here, "src", "index.html"), join(outDir, "index.html"));
copyFileSync(join(here, "src", "editor.css"), join(outDir, "editor.css"));
writeFileSync(
  join(outDir, "VERSION.txt"),
  `CodeMirror 6 bundle built ${new Date().toISOString()}\nSource: web/editor\n`
);
console.log(`Editor bundle written to ${outDir}`);
