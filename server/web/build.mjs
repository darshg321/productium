// Builds the self-hosted Whiteboard page into ../productium_server/web (served at / and /whiteboard).
import { build } from "esbuild";
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";

const out = new URL("../productium_server/web/", import.meta.url).pathname;
rmSync(out, { recursive: true, force: true });
mkdirSync(`${out}assets`, { recursive: true });
// The entry's names carry a content hash: assets are served immutable, so a new build must have new names.
const result = await build({
  entryPoints: { app: "src/main.jsx" }, bundle: true, minify: true, format: "esm", target: "safari16",
  splitting: true, outdir: `${out}assets`, entryNames: "[name]-[hash]", chunkNames: "chunks/[name]-[hash]", jsx: "automatic",
  define: { "process.env.NODE_ENV": '"production"' }, conditions: ["production"], loader: { ".woff2": "file", ".ttf": "file" },
  logLevel: "warning", metafile: true,
});
const entry = Object.entries(result.metafile.outputs).find(([, o]) => o.entryPoint === "src/main.jsx");
const js = `/whiteboard/assets/${entry[0].split("/assets/")[1]}`;
const css = `/whiteboard/assets/${entry[1].cssBundle.split("/assets/")[1]}`;
cpSync("node_modules/@excalidraw/excalidraw/dist/prod/fonts", `${out}assets/fonts`, { recursive: true });
// v2.1 §4.2: installable on the iPad (manifest, icons, a service worker that keeps the page offline).
cpSync("public", out, { recursive: true });
// The laptop agent, so one line sets a laptop up from the page's own server (the menu's Track This Laptop).
for (const [from, to] of [["install.sh", "desk.sh"], ["productium_desk.py", "productium_desk.py"], ["productium-desk.service", "productium-desk.service"]]) {
  cpSync(`../../scripts/desk/${from}`, `${out}${to}`);
}
writeFileSync(`${out}sw.js`, readFileSync(`${out}sw.js`, "utf8").replace('"__SHELL__"', JSON.stringify(["/whiteboard", js, css]).slice(1, -1)));
writeFileSync(`${out}index.html`, `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, viewport-fit=cover, user-scalable=no">
<title>Whiteboard · Productium</title>
<link rel="manifest" href="/whiteboard/manifest.webmanifest">
<link rel="apple-touch-icon" href="/whiteboard/icon-180.png">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="Board">
<meta name="apple-mobile-web-app-status-bar-style" content="default">
<meta name="theme-color" content="#ffffff">
<link rel="stylesheet" href="${css}">
</head><body><div id="root"></div><script type="module" src="${js}"></script></body></html>
`);
