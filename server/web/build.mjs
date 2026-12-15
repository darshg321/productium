// Builds the self-hosted Whiteboard page into ../productium_server/web (served at / and /whiteboard).
import { build } from "esbuild";
import { cpSync, mkdirSync, rmSync, writeFileSync } from "node:fs";

const out = new URL("../productium_server/web/", import.meta.url).pathname;
rmSync(out, { recursive: true, force: true });
mkdirSync(`${out}assets`, { recursive: true });
await build({
  entryPoints: { app: "src/main.jsx" }, bundle: true, minify: true, format: "esm", target: "safari16",
  splitting: true, outdir: `${out}assets`, chunkNames: "chunks/[name]-[hash]", jsx: "automatic", define: { "process.env.NODE_ENV": '"production"' },
  conditions: ["production"], loader: { ".woff2": "file", ".ttf": "file" }, logLevel: "warning",
});
cpSync("node_modules/@excalidraw/excalidraw/dist/prod/fonts", `${out}assets/fonts`, { recursive: true });
// v2.1 §4.2: installable on the iPad (manifest, icons, a service worker that keeps the page offline).
cpSync("public", out, { recursive: true });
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
<link rel="stylesheet" href="/whiteboard/assets/app.css">
</head><body><div id="root"></div><script type="module" src="/whiteboard/assets/app.js"></script></body></html>
`);
